open Node
module P = E2eProcess

let writeFixture = (directory, manifest) => {
  Fs.mkdirSync(Path.join2(directory, "src"), {recursive: true})
  let files = [
    ("package.json", manifest),
    ("src/Demo.res", "let marker = 42\n"),
    (".gitignore", "# keep this\n"),
    ("tsconfig.json", "{\n  \"compilerOptions\": {\"allowJs\": false}\n}\n"),
  ]

  files->Array.forEach(((file, contents)) =>
    Fs.writeFileSync(Path.join2(directory, file), contents)
  )
  files
}

let verifyRejected = async (context, directory, files, message) => {
  let? Ok() = await P.cli(
    context,
    directory,
    ~args=[],
    ~expected=1,
    ~prompts=[("Do you want to add ReScript", "y")],
  )

  let log = Fs.readFileSync(context.P.log.contents)
  Assert.ok(log->String.includes(message), "Expected an actionable preflight error")
  Assert.ok(!(log->String.includes("ReScript version?")), "Package manager check ran too late")

  files->Array.forEach(((file, contents)) =>
    Assert.strictEqual(
      Fs.readFileSync(Path.join2(directory, file)),
      contents,
      ~message=`Changed ${file} despite failing preflight`,
    )
  )
  Assert.ok(!Fs.existsSync(Path.join2(directory, "rescript.json")), "Created a ReScript config")
  Assert.ok(!Fs.existsSync(Path.join2(directory, "node_modules")), "Started an install")
  Ok()
}

let mismatch = (context: P.context, directory) => {
  let files = writeFixture(
    directory,
    "{\"name\":\"existing\",\"scripts\":{\"res:build\":\"existing-build\"}}\n",
  )

  let (lock, expected) = switch context.manager {
  | Npm => ("pnpm-lock.yaml", "pnpm")
  | _ => ("package-lock.json", "npm")
  }

  let marker = "keep this lockfile\n"
  Fs.writeFileSync(Path.join2(directory, lock), marker)
  verifyRejected(
    context,
    directory,
    files->Array.concat([(lock, marker)]),
    `Rerun with ${expected}`,
  )
}

let workspaceMismatch = async (context: P.context, directory) => {
  let child = Path.join([directory, "packages", "app"])
  let files = writeFixture(child, "{\"name\":\"existing\",\"private\":true}\n")
  let declared = switch context.manager {
  | Npm => "pnpm@10.11.0"
  | _ => "npm@10.8.2"
  }

  let parentManifest = Path.join2(directory, "package.json")
  let manifest = `{"name":"workspace","private":true,"workspaces":["packages/*"],"packageManager":"${declared}"}\n`
  Fs.writeFileSync(parentManifest, manifest)
  if context.manager === Npm {
    Fs.writeFileSync(Path.join2(directory, "pnpm-workspace.yaml"), "packages:\n  - 'packages/*'\n")
  }
  let? Ok() = await verifyRejected(context, child, files, "No changes were made.")
  Assert.strictEqual(Fs.readFileSync(parentManifest), manifest)
  Ok()
}

let ambiguous = (context, directory) => {
  let files = writeFixture(directory, "{\"name\":\"existing\",\"private\":true}\n")
  let locks = [("package-lock.json", "keep npm\n"), ("pnpm-lock.yaml", "keep pnpm\n")]
  locks->Array.forEach(((file, contents)) =>
    Fs.writeFileSync(Path.join2(directory, file), contents)
  )
  verifyRejected(
    context,
    directory,
    files->Array.concat(locks),
    "Found conflicting package-manager files",
  )
}

let keepForeignLock = async (context: P.context, directory) => {
  let? Ok(output) = await P.run(context, ["pnpm", "--version"], directory)
  let version = output->String.trim
  let manifest = `{"name":"existing","private":true,"type":"module","packageManager":"pnpm@${version}","dependencies":{"is-number":"7.0.0"}}\n`
  let _ = writeFixture(directory, manifest)
  let? Ok(_) = await P.run(context, ["pnpm", "install", "--lockfile-only"], directory)

  // A stale npm lock is not an invitation to import or delete it.
  let npmLock = Path.join2(directory, "package-lock.json")
  let foreignLock = "{\"name\":\"old-existing\",\"lockfileVersion\":3,\"packages\":{}}\n"
  Fs.writeFileSync(npmLock, foreignLock)

  let? Ok() = await P.cli(
    context,
    directory,
    ~args=[],
    ~expected=0,
    ~prompts=[
      ("Do you want to add ReScript", "y"),
      ("ReScript version?", "\r"),
      ("Where will you put your ReScript source files?", "\r"),
      ("What module system will you use?", "\r"),
      ("Do you want to check generated", "n"),
    ],
  )

  Assert.strictEqual(Fs.readFileSync(npmLock), foreignLock)
  let pnpmLock = Fs.readFileSync(Path.join2(directory, "pnpm-lock.yaml"))
  Assert.ok(pnpmLock->String.includes("rescript:"), "Did not update the project's pnpm lock")
  Assert.ok(pnpmLock->String.includes("is-number:"), "Lost the existing locked dependency")
  let? Ok(_) = await P.run(context, ["pnpm", "run", "res:build"], directory)
  Ok()
}

let nestedStandalone = async (context, directory) => {
  // Included by the broad glob, but explicitly excluded from the workspace.
  // This child has no lockfile, packageManager field, or .git boundary.
  let child = Path.join2(directory, "packages/standalone")
  let _ = writeFixture(child, "{\"name\":\"standalone\",\"type\":\"module\",\"private\":true}\n")
  let parentManifest = "{\"name\":\"parent\",\"private\":true,\"packageManager\":\"pnpm@10.11.0\"}\n"
  let workspace = "packages:\n  - 'packages/*'\n  - '!packages/standalone'\n"
  Fs.writeFileSync(Path.join2(directory, "package.json"), parentManifest)
  Fs.writeFileSync(Path.join2(directory, "pnpm-workspace.yaml"), workspace)

  let? Ok() = await P.cli(
    context,
    child,
    ~args=[],
    ~expected=0,
    ~prompts=[
      ("Do you want to add ReScript", "y"),
      ("ReScript version?", "\r"),
      ("Where will you put your ReScript source files?", "\r"),
      ("What module system will you use?", "\r"),
      ("Do you want to check generated", "n"),
    ],
  )
  let? Ok(_) = await P.run(context, ["npm", "run", "res:build"], child)
  Assert.ok(Fs.existsSync(Path.join2(child, "package-lock.json")), "Standalone npm lock is missing")
  Assert.strictEqual(Fs.readFileSync(Path.join2(directory, "package.json")), parentManifest)
  Assert.strictEqual(Fs.readFileSync(Path.join2(directory, "pnpm-workspace.yaml")), workspace)
  Assert.ok(
    !Fs.existsSync(Path.join2(directory, "package-lock.json")),
    "Changed the parent project",
  )
  Ok()
}
