<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/logo-dark-transparent.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/branding/logo-light-transparent.png">
    <img alt="TERMite logo" src="assets/branding/logo-light-transparent.png" width="280">
  </picture>
</p>

An experimental Datalog engine. Getting there one term at a time.

## Compiler reports

Run `termite examples/path1.tr --report` to write `examples/path1.report.html`
beside the input, or choose a destination with `termite examples/path1.tr --report out.html`.
A successful compilation replaces any existing report at that path.

Open the file directly in a browser. The report starts with **Parsed** and
**Normalize** side by side. Choose any stage in either column, including the
source, or use **Swap** to reverse them. **Single view** expands the left
column. Bookmark the URL to keep your selections.

The comparison aligns relations by name and groups rules by their original
ID. Follow **Original** to show the parsed rule in the opposite column.
Source text stays in file order. Counts in parentheses show changes from the
preceding compiler stage regardless of the selected columns. Timings exclude
report rendering.

The HTML file works offline. With JavaScript disabled it shows all stages
in order with links between them.
