package tests

import "core:fmt"
import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"

import compiler ".."
import parser "../../parser"
import theme "../../theme"

@(test)
test_validate_expression_contexts :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    input := `def valid(x + 1), other("ok"): (bar(-x), x = y * 2) ; (true, false)
def foo(x): x + 1
def foo(x): x
def foo(x): bar(x), 42 ; x * 2
def foo(x): bar((x ; y))
def foo((x = 1)): true
def foo(x): x = -true
def foo(x): x + (y = 1) = 2`
    reader := strings.Reader{s = input}
    source := parser.Source{stream = strings.reader_to_stream(&reader), lines = parser.source_lines(input, allocator)}
    p := parser.init(source, allocator)
    c := compiler.Compiler{program = parser.parse(&p)}
    defer delete(c.diagnostics)
    testing.expect_value(t, len(p.diagnostics), 0)
    if len(p.diagnostics) != 0 { return }

    compiler.validate(&c)
    expected := [?]string{"x + 1", "x", "42", "x * 2", "(x ; y)", "(x = 1)", "true", "(y = 1)"}
    testing.expect_value(t, len(c.diagnostics), len(expected))
    for d, i in c.diagnostics {
        if i >= len(expected) { break }
        testing.expect_value(t, d.kind, .Compile)
        testing.expect_value(t, input[d.primary.start.offset:d.primary.stop.offset], expected[i])
        want := i < 4 ? "logical expression" : "value"
        found := i < 4 ? "value" : "logical expression"
        if i == 0 || i == 3 { found = "arithmetic expression" }
        testing.expect(t, strings.contains(d.message, fmt.tprintf("%s%s%s", theme.EXPECTED, want, theme.RESET)))
        testing.expect(t, strings.contains(d.message, fmt.tprintf("%s%s%s", theme.ERROR, found, theme.RESET)))
    }
}
