package tests

import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"

import parser ".."
import "../../test_utils"

@(test)
test_expressions :: proc(t: ^testing.T) { arena: vmem.Arena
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

        p := parser.init(parser.Source{stream = stream, lines = parser.source_lines(input, allocator)}, allocator)
        e := parser.parse_expr(&p)
        actual := test_utils.to_string(&p, e)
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
def bad(): x !def good(): true
def incomplete(): foo(1
decl last()
def unfinished(): foo(`
    reader := strings.Reader{s = input}
    p := parser.init(parser.Source{
        stream = strings.reader_to_stream(&reader),
        lines = parser.source_lines(input, allocator),
    }, allocator)
    program := parser.parse(&p)
    testing.expect_value(t, len(program.relations), 2)
    testing.expect(t, "kept" in program.relations && "last" in program.relations)
    if testing.expect_value(t, len(program.rules), 1) {
        testing.expect_value(t, program.rules[0].head[0].op, "good")
    }
}

@(test)
test_source_lines :: proc(t: ^testing.T) {
    lines := parser.source_lines("α\rb\r\n\nc\r", context.temp_allocator)
    if !testing.expect_value(t, len(lines), 5) { return }
    for expected, i in ([?]parser.Source_Line{{"α", 0}, {"b", 3}, {"", 6}, {"c", 7}, {"", 9}}) {
        testing.expect_value(t, lines[i], expected)
    }
}
