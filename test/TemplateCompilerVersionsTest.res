open Node

let versions = [
  "12.0.0",
  "12.3.2-beta.1",
  "11.1.4",
  "12.10.0",
  "12.3.1",
  "12.0.0-alpha.1",
  "13.0.0",
]

Test.describe("Template compiler versions", () => {
  Test.test("Xote variants and ResX only offer stable ReScript 12", () => {
    [
      Templates.xoteTemplateName,
      Templates.xoteSsrTemplateName,
      Templates.resXTemplateName,
    ]->Array.forEach(
      template =>
        Templates.filterCompilerVersions(template, versions)->Assert.deepStrictEqual(
          ["12.10.0", "12.3.1", "12.0.0"],
          template,
        ),
    )
  })

  Test.test("Basic, Vite, and Next.js keep the usual compiler choices", () => {
    [
      Templates.basicTemplateName,
      Templates.viteTemplateName,
      Templates.nextjsTemplateName,
    ]->Array.forEach(
      template =>
        Templates.filterCompilerVersions(template, versions)->Assert.deepStrictEqual(
          versions,
          template,
        ),
    )
  })
})
