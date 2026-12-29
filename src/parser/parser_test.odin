#+private file
package parser

import "core:io"
import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"

@(test)
test_list_separators :: proc(t: ^testing.T) {
    input := `decl missing(x:Int y:Int)
decl trailing(x:Int,)
decl repeated(x:Int,,y:Int)
def missing(x y): true
def trailing(x,): true
def repeated(x,,y): true
decl empty()
decl pair(x:Int,y:Int)
def pair(x,y): empty()`
    reader := strings.Reader{s = input}
    p := init(Source{stream = strings.reader_to_stream(&reader)}, context.temp_allocator)
    program := parse(&p)
    testing.expect_value(t, len(p.diagnostics), 6)
    testing.expect_value(t, len(program.relations), 2)
    testing.expect(t, "empty" in program.relations && "pair" in program.relations)
    if testing.expect_value(t, len(program.rules), 1) {
        testing.expect_value(t, program.rules[0].head[0].op, "pair")
        testing.expect_value(t, len(program.rules[0].head[0].args), 2)
    }
}

@(test)
test_expressions :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    inputs := make(map[string]string, allocator)

    inputs["truexyz + 113 * (1 - 1234)\n"] = "(truexyz + (113 * (1 - 1234)))"
    inputs["truexyz + 113 * 1 - 1234\n"] = "((truexyz + (113 * 1)) - 1234)"
    inputs["defa + decla * falsea\n"] = "(defa + (decla * falsea))"
    inputs["x % 2 ^ 123 - 3\n"] = "((x % (2 ^ 123)) - 3)"
    inputs["x ^ 2 ^ 10"] = "(x ^ (2 ^ 10))"
    inputs["a - b - c"] = "((a - b) - c)"
    inputs["a / b * c"] = "((a / b) * c)"
    inputs["a * b / c"] = "((a * b) / c)"
    inputs["a ^ b ^ c"] = "(a ^ (b ^ c))"
    inputs["a + b % c"] = "(a + (b % c))"
    inputs["a + b % c ^ d % e + f"] = "((a + ((b % (c ^ d)) % e)) + f)"
    inputs["a-b-c"] = "((a - b) - c)"
    inputs["-a ^ b"] = "-(a ^ b)"
    inputs["a ^ -b"] = "(a ^ -b)"

    inputs["a = b"] = "=(a, b)"
    inputs["a + 1 < b * 2"] = "<((a + 1), (b * 2))"
    inputs["a < b, c = d"] = "(<(a, b) , =(c, d))"
    inputs["a = b ; c != d"] = "(=(a, b) ; !=(c, d))"
    inputs["a ; b, c"] = "(a ; (b , c))"
    inputs["a, b ; c, d"] = "((a , b) ; (c , d))"
    inputs["(a ; b), c"] = "((a ; b) , c)"
    inputs["a < b ; c < d, e >= f"] = "(<(a, b) ; (<(c, d) , >=(e, f)))"
    inputs["x > 1, y > 2, z > 3"] = "(>(x, 1) , >(y, 2) , >(z, 3))"
    inputs["x > 1, y > 2; z > 3"] = "((>(x, 1) , >(y, 2)) ; >(z, 3))"

    // TODO: this should fail
    // inputs["(x > 1) ; (x + 1)"] = ..

    for input, expected in inputs {
        reader := strings.Reader{s = input}
        stream := strings.reader_to_stream(&reader)

        p := init(Source{stream = stream, lines = source_lines(input, allocator)}, allocator)
        e, ok := parse_expr(&p, 0, .Any, Diagnostic{message = "Expected expression", primary = peek_token(&p).range})
        if !testing.expect(t, ok) { continue }
        actual := expr_to_string(e, p.allocator)
        testing.expect_value(t, actual, expected)
    }
}

@(test)
test_lexical_recovery :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    input := `@ junk !decl kept(x:Int)
decl broken(x: @)
def bad(@): true
def bad(): 123abc + 42
def bad(): 1 + (@)
def bad(): foo(1, @)
def bad(): x <
    "αβ" < 3
def kept_rule(): x !def good(): true
def incomplete(): foo(1
decl last()
def unfinished(): foo(`
    reader := strings.Reader{s = input}
    p := init(Source{
        stream = strings.reader_to_stream(&reader),
        lines = source_lines(input, allocator),
    }, allocator)
    program := parse(&p)
    testing.expect_value(t, len(program.relations), 2)
    testing.expect(t, "kept" in program.relations && "last" in program.relations)
    if testing.expect_value(t, len(program.rules), 2) {
        testing.expect_value(t, program.rules[0].head[0].op, "kept_rule")
        testing.expect_value(t, program.rules[0].body.op, "x")
        testing.expect_value(t, program.rules[1].head[0].op, "good")
    }
}

@(test)
test_stray_token_between_rules :: proc(t: ^testing.T) {
    reader := strings.Reader{s = "def first(): x !def second(): true"}
    p := init(Source{stream = strings.reader_to_stream(&reader)}, context.temp_allocator)
    program := parse(&p)
    testing.expect_value(t, len(p.diagnostics), 1)
    testing.expect_value(t, len(program.rules), 2)
}

@(test)
test_source_lines :: proc(t: ^testing.T) {
    lines := source_lines("α\rb\r\n\nc\r", context.temp_allocator)
    if !testing.expect_value(t, len(lines), 5) { return }
    for expected, i in ([?]Source_Line{{"α", 0}, {"b", 3}, {"", 6}, {"c", 7}, {"", 9}}) {
        testing.expect_value(t, lines[i], expected)
    }
}

@(test)
test_stream_error_count :: proc(t: ^testing.T) {
    fail_at_eof :: proc(
        data: rawptr,
        mode: io.Stream_Mode,
        p: []byte,
        offset: i64,
        whence: io.Seek_From,
    ) -> (i64, io.Error) {
        source := (^io.Stream)(data)
        n, err := source.procedure(source.data, mode, p, offset, whence)
        if err == .EOF { return n, .Unexpected_EOF }
        return n, err
    }

    // The second input triggers a syntax error before the read fails during recovery.
    for prefix, i in ([?]string{"def f(): partial", "def f(): , partial"}) {
        reader := strings.Reader{s = prefix}
        source := strings.reader_to_stream(&reader)
        p := init(Source{
            stream = io.Stream{procedure = fail_at_eof, data = &source},
        }, context.temp_allocator)
        program := parse(&p)
        if testing.expect_value(t, len(p.diagnostics), i + 1) {
            testing.expect(t, p.diagnostics[i].kind == .Input)
        }
        testing.expect_value(t, len(program.rules), 0)
    }
}

@(test)
test_operand_ranges :: proc(t: ^testing.T) {
    for input in ([?]string{"true", "false", "-x", "-x ^ 2"}) {
        reader := strings.Reader{s = input}
        p := init(Source{stream = strings.reader_to_stream(&reader)}, context.temp_allocator)
        e, ok := parse_expr(&p, 0, .Any, Diagnostic{message = "Expected expression", primary = peek_token(&p).range})
        if !testing.expect(t, ok) { continue }
        testing.expect_value(t, e.first_token.range.start.offset, 0)
        testing.expect_value(t, e.last_token.range.stop.offset, len(input))
    }
}
