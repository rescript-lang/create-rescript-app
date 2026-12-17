type versions = {rescriptVersion: string, rescriptCoreVersion: option<string>}

let rescriptVersionRange: string

let getDefaultVersions: (~filter: array<string> => array<string>=?, unit) => promise<versions>

let promptVersions: (~filter: array<string> => array<string>=?, unit) => promise<versions>

let installVersions: (
  versions,
  ~packageManagerInfo: PackageManagers.packageManagerInfo,
  ~newProject: bool,
) => promise<unit>

let usesRewatch: versions => bool
