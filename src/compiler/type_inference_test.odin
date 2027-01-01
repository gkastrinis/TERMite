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
        testing.expect_value(t, c.program.relations["result"].types[0], .Int)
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
        testing.expect_value(t, c.program.relations["left"].types[0], .Int)
        testing.expect_value(t, c.program.relations["right"].types[0], .Int)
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
    testing.expect_value(t, c.program.relations["yes"].types[0], .Int)
    testing.expect_value(t, c.program.relations["no"].types[0], .Str)
}

@(test)
test_unary_minus_types :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    valid := infer_test_input(t, "def neg(x, y): y = -x")
    testing.expect_value(t, len(valid.diagnostics), 0)
    testing.expect_value(t, valid.program.relations["neg"].types[0], .Int)
    testing.expect_value(t, valid.program.relations["neg"].types[1], .Int)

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

@(test)
test_declared_relation_types :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    c := infer_test_input(t, `decl source(id:Int, name:Str, value:Any)
def result(x, y, z): source(x, y, z)`)
    testing.expect_value(t, len(c.diagnostics), 0)
    types := c.program.relations["result"].types
    testing.expect_value(t, types[0], .Int)
    testing.expect_value(t, types[1], .Str)
    testing.expect_value(t, types[2], .Any)
}

@(test)
test_resolve_relations :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    c := infer_test_input(t, `decl known(id:Int)
def known(x, y): unknown(x, y)
def result(x): unknown(x)
def result(y): unknown(y)
def result(x, y): unknown(x, y)
def result(z): unknown(z)`)
    testing.expect(t, "unknown" not_in c.program.relations)
    known := c.program.relations["known"]
    testing.expect_value(t, known.fields[0], "id")
    testing.expect_value(t, known.types[0], .Int)
    result := c.program.relations["result"]
    testing.expect_value(t, result.arity, 1)
    testing.expect_value(t, result.fields[0], "")
    testing.expect_value(t, result.types[0], .Any)
    testing.expect_value(t, len(c.diagnostics), 2)
    if len(c.diagnostics) == 2 {
        testing.expect_value(t, c.diagnostics[0].hint, "Previously declared at (1:6)")
        testing.expect_value(t, c.diagnostics[1].hint, "Arity inferred from rules at (3:5) (4:5)")
        testing.expect_value(t, c.diagnostics[1].primary.start.row, 5)
    }
}

@(test)
test_collect_body_arities :: proc(t: ^testing.T) {
    context.allocator = context.temp_allocator
    c := infer_test_input(t, `decl known(id:Int)
def first(x): later(x, x)
def second(x): later(x), known(x, x), pair(x)
def later(x): unknown(x)
def pair(x, y): unknown(x, y)`)
    testing.expect_value(t, len(c.diagnostics), 3)
    if len(c.diagnostics) == 3 {
        testing.expect_value(t, c.diagnostics[0].hint, "Arity inferred from rules at (4:5)")
        testing.expect_value(t, c.diagnostics[1].hint, "Declared at (1:6)")
        testing.expect_value(t, c.diagnostics[2].hint, "Arity inferred from rules at (5:5)")
    }
}
