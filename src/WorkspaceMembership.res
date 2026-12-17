open Node

@module("yaml") external parseYaml: string => JSON.t = "parse"

type globOptions = {nonegate: bool}
@module("picomatch") @scope("default")
external isMatch: (string, string, globOptions) => bool = "isMatch"

let pathsFromPackageJson = (manifest: option<JSON.t>) =>
  switch manifest {
  | Some(Object(dict{"workspaces": JSON.Array(paths)}))
  | Some(Object(dict{"workspaces": JSON.Object(dict{"packages": JSON.Array(paths)})})) => paths
  | _ => []
  }

let pathsFromPnpm = async path => {
  let contents = await Fs.Promises.readFile(path)
  switch contents->parseYaml {
  | Object(dict{"packages": JSON.Array(paths)}) => paths
  | _ => []
  }
}

let matchesPatterns = (relative, paths) => {
  let patterns = paths->Array.filterMap(JSON.Decode.string)
  let (includes, excludes) =
    patterns->Array.partition(pattern =>
      !(pattern->String.startsWith("!")) || pattern->String.startsWith("!(")
    )

  let matches = pattern => {
    let normalized = pattern->String.replaceRegExp(/^\.\/|\/$/g, "")
    isMatch(relative, normalized, {nonegate: true})
  }

  includes->Array.some(matches) &&
    !(excludes->Array.some(pattern => matches(pattern->String.slice(~start=1))))
}

let containsProject = async (~project, ~workspace, ~manifest) => {
  let relative = Path.relative(workspace, project)->String.replaceAll("\\", "/")
  let declared =
    manifest
    ->Option.flatMap(json => json->JsonUtils.getStringValue(~fieldName="packageManager"))
    ->Option.flatMap(value => value->String.split("@")->Array.get(0))

  let pnpmWorkspace = Path.join2(workspace, "pnpm-workspace.yaml")
  let paths = switch declared {
  | Some("npm" | "yarn" | "bun") => pathsFromPackageJson(manifest)
  | Some("pnpm") | None if Fs.existsSync(pnpmWorkspace) => await pathsFromPnpm(pnpmWorkspace)
  | Some("pnpm") => []
  | _ => pathsFromPackageJson(manifest)
  }

  relative !== "" &&
  !(relative->String.split("/")->Array.includes("node_modules")) &&
  matchesPatterns(relative, paths)
}
