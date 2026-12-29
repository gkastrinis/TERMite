package parser

import "core:fmt"
import "core:strings"
import theme "../theme"
import tokenizer "../tokenizer"

Diagnostic :: struct {
    kind: enum {Syntax, Input},
    message: string,
    primary: tokenizer.Range,
    secondary: tokenizer.Range,
    hint: string,
}

@private
diagnostic_span :: proc(source: Source, span: tokenizer.Range) -> (string, int, int, bool) {
    first, last := span.start, span.stop
    row := int(first.row) - 1
    line: Source_Line
    has_span := row >= 0 && row < len(source.lines) && first.row == last.row
    if has_span { line = source.lines[row] }
    lo, hi := first.offset - line.offset, last.offset - line.offset
    has_span = has_span && lo >= 0 && hi >= lo && hi <= len(line.text)

    return line.text, lo, hi, has_span
}

render_diagnostic :: proc(source: Source, d: Diagnostic) {
    first, last := d.primary.start, d.primary.stop
    line, lo, hi, has_span := diagnostic_span(source, d.primary)
    label := d.kind == .Input ? "Input error" : "Syntax error"
    buf: strings.Builder
    defer strings.builder_destroy(&buf)
    defer { theme.print_error(label, strings.to_string(buf)) }
    fmt.sbprintf(&buf, "%s%s%s(%v:%v)%s %s",
        theme.FILE, source.name, theme.LOCATION, first.row, first.col, theme.RESET, d.message)

    if d.kind == .Input || !has_span { return }
    fmt.sbprintf(&buf, "\n%s%s%s%s%s\n", line[:lo], theme.ERROR, line[lo:hi], theme.RESET, line[hi:])

    start, stop := int(first.col)-1, int(last.col)-1
    space_stop := start
    if d.secondary != (tokenizer.Range{}) {
        anchor := d.secondary.start
        if anchor.row == first.row && anchor.col > 0 && anchor.col < first.col {
            space_stop = int(anchor.col)-1
        }
    }
    for i in 0..< space_stop { fmt.sbprint(&buf, ' ') }
    fmt.sbprint(&buf, theme.ERROR)
    for i in space_stop..<start { fmt.sbprint(&buf, '~') }
    for i in start..<max(start+1, stop) { fmt.sbprint(&buf, '^') }
    fmt.sbprint(&buf, theme.RESET)

    if d.hint != "" { fmt.sbprintf(&buf, "\n%s%s%s", theme.HINT, d.hint, theme.RESET) }
}

