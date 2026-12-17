open Node

type packageManager =
  | Npm
  | Yarn1
  | YarnBerry
  | Pnpm
  | Bun

type packageManagerInfo = {
  packageManager: packageManager,
  command: string,
}

let defaultPackagerInfo = {packageManager: Npm, command: "npm"}

@scope(("process", "env"))
external npm_execpath: option<string> = "npm_execpath"

@scope(("process", "env"))
external npm_config_user_agent: option<string> = "npm_config_user_agent"

let isPnpmUserAgent = () =>
  switch npm_config_user_agent {
  | Some(userAgent) =>
    userAgent
    ->String.toLowerCase
    ->String.split(" ")
    ->Array.some(segment => segment->String.startsWith("pnpm/"))
  | None => false
  }

let getPackageManagerInfo = async () =>
  // Note: pnpm does not set npm_execpath
  switch npm_execpath {
  | None if isPnpmUserAgent() => {packageManager: Pnpm, command: "pnpm"}
  | None => defaultPackagerInfo
  | Some(execPath) =>
    // #58: Windows: packageManager may be something like
    // "C:\Program Files\nodejs\node_modules\npm\bin\npm-cli.js".
    //
    // Therefore, packageManager needs to be in quotes, and we need to prepend "node "
    // if packageManager points to a JS file, otherwise the invocation will hang.
    let maybeNode = execPath->String.endsWith("js") ? "node " : ""
    let command = `${maybeNode}"${execPath}"`

    // Note: exec path may be something like
    // /usr/local/lib/node_modules/npm/bin/npm-cli.js
    // So we have to check for substrings here.
    let filename = Path.parse(execPath).name->String.toLowerCase

    let packageManager = switch () {
    | _ if filename->String.includes("yarn") =>
      let versionResult = await Promisified.ChildProcess.exec(`${command} --version`)
      let version = versionResult.stdout->String.trim
      let isYarn1 = CompareVersions.compareVersions(version, "2.0.0")->Ordering.isLess

      Some(isYarn1 ? Yarn1 : YarnBerry)
    | _ if filename->String.includes("pnpm") => Some(Pnpm) // in case pnpm sets npm_execpath in a future version
    | _ if filename->String.includes("npm") => Some(Npm) // make sure this goes after pnpm ...
    | _ if filename->String.includes("bun") => Some(Bun)
    | _ => None
    }

    switch packageManager {
    | Some(packageManager) => {packageManager, command}
    | None => defaultPackagerInfo
    }
  }

let managerName = (manager: packageManager) =>
  switch manager {
  | Npm => "npm"
  | Yarn1 | YarnBerry => "yarn"
  | Pnpm => "pnpm"
  | Bun => "bun"
  }

let projectMarkers = [
  ("package-lock.json", "npm"),
  ("npm-shrinkwrap.json", "npm"),
  ("pnpm-lock.yaml", "pnpm"),
  ("pnpm-workspace.yaml", "pnpm"),
  ("yarn.lock", "yarn"),
  ("bun.lock", "bun"),
  ("bun.lockb", "bun"),
]

let managerInDirectory = (directory, manifest) => {
  switch manifest->Option.flatMap(json =>
    json->JsonUtils.getStringValue(~fieldName="packageManager")
  ) {
  | Some(declared) =>
    switch declared->String.split("@")->Array.get(0) {
    | Some(("npm" | "yarn" | "pnpm" | "bun") as name) => Ok(Some(name))
    | _ => Error(`Unsupported packageManager in package.json: "${declared}". No changes were made.`)
    }
  | None =>
    let managers =
      projectMarkers
      ->Array.filterMap(((file, manager)) =>
        Fs.existsSync(Path.join2(directory, file)) ? Some(manager) : None
      )
      ->Set.fromArray
      ->Set.toArray

    switch managers {
    | [manager] => Ok(Some(manager))
    | [] => Ok(None)
    | _ =>
      Error(
        "Found conflicting package-manager files. Set packageManager in package.json and rerun. No changes were made.",
      )
    }
  }
}

let rec workspaceManager = async (project, directory) => {
  let parent = Path.dirname(directory)
  if parent === directory || Fs.existsSync(Path.join2(directory, ".git")) {
    Ok(None)
  } else {
    let path = Path.join2(parent, "package.json")
    let manifest = if Fs.existsSync(path) {
      Some(await JsonUtils.readJsonFile(path))
    } else {
      None
    }

    if await WorkspaceMembership.containsProject(~project, ~workspace=parent, ~manifest) {
      switch managerInDirectory(parent, manifest) {
      | Ok(None) => await workspaceManager(project, parent)
      | result => result
      }
    } else {
      await workspaceManager(project, parent)
    }
  }
}

let checkExistingProject = async (info, manifest) => {
  let directory = Process.cwd()
  let expected = switch managerInDirectory(directory, Some(manifest)) {
  | Ok(None) => await workspaceManager(directory, directory)
  | result => result
  }

  switch expected {
  | Ok(Some(manager)) if manager !== managerName(info.packageManager) =>
    Error(
      `This project uses ${manager}, but the CLI was launched with ${managerName(
          info.packageManager,
        )}. Rerun with ${manager}. No changes were made.`,
    )
  | Ok(_) => Ok()
  | Error(message) => Error(message)
  }
}
