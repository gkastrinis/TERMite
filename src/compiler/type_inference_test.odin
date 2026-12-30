package compiler

import "core:fmt"
import "core:strings"
import "core:testing"
import parser "../parser"

@private
infer_test_input :: proc(t: ^testing.T, input: string) -> Compiler {
    reader := strings.Reader{s = input}
    source := parser.Source{stream = strings.reader_to_stream(&reader), lines = parser.source_lines(input, context.allocator)}
    p := parser.init(source, context.allocator)
    c := Compiler{program = parser.parse(&p)}
    testing.expect_value(t, len(p.diagnostics), 0)
    normalize(&c)
    infer_types(&c)
    return c
}

@(test)
test_binary_arithmetic_types :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    for op in ([]string{"+", "-", "*", "/", "%", "^"}) {
        input := fmt.aprintf("def result(y): y = 8 %s 2", op)
        c := infer_test_input(t, input)
        testing.expect_value(t, len(c.diagnostics), 0)
        testing.expect(t, op not_in c.program.relations, input)
        testing.expect_value(t, c.program.relations["result"].types[0], TYPE_INT)
    }
}

@(test)
test_comparison_types :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    for op in ([]string{"=", "!=", "<", "<=", ">", ">="}) {
        input := fmt.aprintf(`def left(x): x %s 1
def right(x): 1 %s x
def conflict(x): x = 1, x %s "a"`, op, op, op)
        c := infer_test_input(t, input)
        testing.expect(t, op not_in c.program.relations, input)
        testing.expect_value(t, c.program.relations["left"].types[0], TYPE_INT)
        testing.expect_value(t, c.program.relations["right"].types[0], TYPE_INT)
        testing.expect_value(t, len(c.diagnostics), 1)
        if len(c.diagnostics) == 1 {
            d := c.diagnostics[0]
            expected := op == "=" ? "Equality requires matching types" : "Comparison requires matching types"
            testing.expect(t, strings.contains(d.message, expected))
            testing.expect_value(t, input[d.primary.start.offset:d.primary.stop.offset], `"a"`)
        }
    }
}

@(test)
test_boolean_constants :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    c := infer_test_input(t, `def yes(1): true
def no("a"): false`)
    testing.expect_value(t, len(c.diagnostics), 0)
    testing.expect(t, "$true" not_in c.program.relations)
    testing.expect(t, "$false" not_in c.program.relations)
    testing.expect_value(t, c.program.relations["yes"].types[0], TYPE_INT)
    testing.expect_value(t, c.program.relations["no"].types[0], TYPE_STR)
}

@(test)
test_unary_minus_types :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    valid := infer_test_input(t, "def neg(x, y): y = -x")
    testing.expect_value(t, len(valid.diagnostics), 0)
    testing.expect_value(t, valid.program.relations["neg"].types[0], TYPE_INT)
    testing.expect_value(t, valid.program.relations["neg"].types[1], TYPE_INT)

    for input, i in ([]string{
        `def conflict(y): y = "a", y = -1`,
        `def conflict(y): y = -"b"`,
        `def conflict(y): y = "a", y = -"b"`,
    }) {
        c := infer_test_input(t, input)
        testing.expect_value(t, len(c.diagnostics), 1)
        if len(c.diagnostics) == 1 {
            d := c.diagnostics[0]
            testing.expect(t, strings.contains(d.message, "Unary minus requires"))
            expected := i == 0 ? "y" : `"b"`
            testing.expect_value(t, input[d.primary.start.offset:d.primary.stop.offset], expected)
        }
    }
}
