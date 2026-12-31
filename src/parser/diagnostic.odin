package parser

import "core:fmt"
import "core:strings"

import theme "../theme"

import tokenizer "../tokenizer"

Diagnostic :: struct {
    kind: enum {Syntax, Input, Compile},
    message: string,
    argument: string, // Optional format argument consumed when recording the diagnostic.
    primary: tokenizer.Range,
    secondary: tokenizer.Range,
    hint: string,
}

render_diagnostic :: proc(source: Source, d: Diagnostic) {
    label: string
    switch d.kind {
    case .Syntax:  label = "Syntax error"
    case .Input:   label = "Input error"
    case .Compile: label = "Error"
    }
    buf: strings.Builder
    defer strings.builder_destroy(&buf)
    format_diagnostic(&buf, source, d)
    theme.print_error(label, strings.to_string(buf))
}

@private
record_diagnostic :: proc(parser: ^Parser, diagnostic: Diagnostic) {
    d := diagnostic
    if d.argument != "" {
        d.message = fmt.aprintf(d.message, d.argument, allocator = parser.allocator)
        d.argument = ""
    }
    append(&parser.diagnostics, d)
}

@private
format_diagnostic :: proc(buf: ^strings.Builder, source: Source, d: Diagnostic) {
    first := d.primary.start
    fmt.sbprintf(buf, "%s%s%s(%v:%v)%s %s",
        theme.FILE, source.name, theme.LOCATION, first.row, first.col, theme.RESET, d.message)

    line, lo, hi, has_span := diagnostic_span(source, d.primary)
    if d.kind == .Input || !has_span { return }
    anchor := d.secondary.start
    split := lo
    if anchor.row == first.row && anchor.col > 0 && anchor.col < first.col {
        split = clamp(lo - (first.offset - anchor.offset), 0, lo)
    }

    strings.write_byte(buf, '\n')
    space_stop := write_source_segment(buf, line[:split], 0)
    start := write_source_segment(buf, line[split:lo], space_stop)
    strings.write_string(buf, theme.ERROR)
    stop := write_source_segment(buf, line[lo:hi], start)
    strings.write_string(buf, theme.RESET)
    end := hi
    if d.secondary.stop.row == first.row {
        end = clamp(hi + d.secondary.stop.offset - d.primary.stop.offset, hi, len(line))
    }
    underline_end := write_source_segment(buf, line[hi:end], stop)
    write_source_segment(buf, line[end:], underline_end)
    strings.write_byte(buf, '\n')

    for _ in 0..<space_stop { fmt.sbprint(buf, ' ') }
    fmt.sbprint(buf, theme.ERROR)
    for _ in space_stop..<start { fmt.sbprint(buf, '~') }
    for _ in start..<max(start + 1, stop) { fmt.sbprint(buf, '^') }
    for _ in max(start + 1, stop)..<underline_end { fmt.sbprint(buf, '~') }
    fmt.sbprint(buf, theme.RESET)

    if d.hint != "" { fmt.sbprintf(buf, "\n%s%s%s", theme.HINT, d.hint, theme.RESET) }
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

@private
write_source_segment :: proc(buf: ^strings.Builder, text: string, column: int) -> int {
    TAB_WIDTH :: 4
    col := column
    for r in text {
        if r == '\t' {
            spaces := TAB_WIDTH - col % TAB_WIDTH
            for _ in 0..<spaces { strings.write_byte(buf, ' ') }
            col += spaces
        } else {
            strings.write_rune(buf, r)
            col += 1
        }
    }
    return col
}
