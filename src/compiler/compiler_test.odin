package compiler

import "core:strings"
import "core:testing"
import parser "../parser"

@private
compile_string :: proc(input: string) -> (Compiler, bool) {
    reader := strings.Reader{s = input}
    source := parser.Source{
        stream = strings.reader_to_stream(&reader),
        lines = parser.source_lines(input, context.allocator),
    }
    return compile(source)
}

@private
compile_test_input :: proc(t: ^testing.T, input: string) -> Compiler {
    c, _ := compile_string(input)
    for d in c.diagnostics {
        testing.expect(t, d.kind == .Compile, d.message)
    }
    return c
}

@(test)
test_compile_returns_parser_diagnostics :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    input := "def broken(x):"
    c, ok := compile_string(input)
    testing.expect(t, !ok)
    testing.expect(t, len(c.diagnostics) > 0)
    for d in c.diagnostics { testing.expect(t, d.kind == .Syntax) }
    testing.expect(t, c.original_rules == nil)
}
