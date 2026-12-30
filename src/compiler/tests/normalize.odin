package tests

import "core:mem"
import vmem "core:mem/virtual"
import "core:strings"
import "core:testing"

import compiler ".."
import parser "../../parser"

rule_to_string :: proc(allocator: mem.Allocator, rule: parser.Rule) -> string {
    builder := strings.builder_make(allocator = allocator)
    for arg, i in rule.head {
        if i > 0 { strings.write_string(&builder, ", ") }
        strings.write_string(&builder, parser.expr_to_string(arg, allocator))
    }
    strings.write_string(&builder, ": ")
    strings.write_string(&builder, parser.expr_to_string(rule.body, allocator))
    return strings.to_string(builder)
}

@(test)
test_normalize :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    inputs := make(map[string]string, allocator)

    inputs["def foo(x, y): bar(x, y)"] = "foo(x, y): bar(x, y)"
    inputs["def foo(x): bar(x + 1)"] = "foo(x): (bar($1) , +(x, 1, $1))"
    inputs["def foo(x * 2): bar(x)"] = "foo($1): (bar(x) , *(x, 2, $1))"
    inputs["def foo(x): bar(x + 1), baz(x * 2)"] = "foo(x): (bar($1) , +(x, 1, $1) , baz($2) , *(x, 2, $2))"
    inputs["def foo(x, y), bar(x, y): baz(x, y)"] = "foo(x, y), bar(x, y): baz(x, y)"
    inputs["def foo(x, y): (bar(x) ; baz(y / 2))"] = "foo(x, y): bar(x)\nfoo(x, y): (baz($1) , /(y, 2, $1))"
    inputs["def foo(x, y): (bar(x), baz(y / 2)) ; (qux(x), quux(y))"] = "foo(x, y): (bar(x) , baz($1) , /(y, 2, $1))\nfoo(x, y): (qux(x) , quux(y))"

    // Operator examples in examples/norm.tr
    inputs["def neg(y): y = -x"] = "neg(y): --(x, y)"
    inputs["def reverse_neg(y): -x = y"] = "reverse_neg(y): --(x, y)"
    inputs["def remainder(y): y = x % 3"] = "remainder(y): %(x, 3, y)"
    inputs["def power(y): x ^ 2 = y"] = "power(y): ^(x, 2, y)"
    inputs["def powers(y): y = x ^ 2 ^ 3"] = "powers(y): (^(x, $1, y) , ^(2, 3, $1))"
    inputs["def nested(y): y = -(x % 3)"] = "nested(y): (--($1, y) , %(x, 3, $1))"
    inputs["def square(x ^ 2): num(x)"] = "square($1): (num(x) , ^(x, 2, $1))"
    inputs["def negative(x): num(-x)"] = "negative(x): (num($1) , --(x, $1))"
    inputs["def same(x): x % 3 = x ^ 2"] = "same(x): (=($1, $2) , %(x, 3, $1) , ^(x, 2, $2))"
    inputs["def different(x): x % 3 != -x"] = "different(x): (!=($1, $2) , %(x, 3, $1) , --(x, $2))"
    inputs["def less(x): x % 3 < -x"] = "less(x): (<($1, $2) , %(x, 3, $1) , --(x, $2))"
    inputs["def at_most(x): x % 3 <= -x"] = "at_most(x): (<=($1, $2) , %(x, 3, $1) , --(x, $2))"
    inputs["def greater(x): x % 3 > -x"] = "greater(x): (>($1, $2) , %(x, 3, $1) , --(x, $2))"
    inputs["def at_least(x): x % 3 >= -x"] = "at_least(x): (>=($1, $2) , %(x, 3, $1) , --(x, $2))"

    inputs["def combined(x + 1): bar(x * 2)"] = "combined($2): (bar($1) , *(x, 2, $1) , +(x, 1, $2))"
    inputs["def shifted(x + 1): bar(x) ; baz(x)"] = "shifted($1): (bar(x) , +(x, 1, $1))\nshifted($1): (baz(x) , +(x, 1, $1))"
    inputs["def increment(x + 1), double(x * 2): baz(x)"] = "increment($1), double($2): (baz(x) , +(x, 1, $1) , *(x, 2, $2))"
    inputs["def mixed(x): base(x), (a(x) ; b(x), c(x) ; d(x)), (e(x) ; f(x))"] = `mixed(x): (base(x) , a(x) , e(x))
mixed(x): (base(x) , b(x) , c(x) , e(x))
mixed(x): (base(x) , d(x) , e(x))
mixed(x): (base(x) , a(x) , f(x))
mixed(x): (base(x) , b(x) , c(x) , f(x))
mixed(x): (base(x) , d(x) , f(x))`
    inputs["def combinations(x): (a(x + 1) ; b(x)), (c(x) ; d(x * 2))"] = "combinations(x): (a($1) , +(x, 1, $1) , c(x))\ncombinations(x): (b(x) , c(x))\ncombinations(x): (a($1) , +(x, 1, $1) , d($2) , *(x, 2, $2))\ncombinations(x): (b(x) , d($2) , *(x, 2, $2))"
    inputs["def constant(x): x + 1 = 42"] = "constant(x): (=($1, 42) , +(x, 1, $1))"
    inputs["def balanced(x): (x + 1) * 2 = (x - 1) / 3"] = "balanced(x): (=($2, $4) , +(x, 1, $1) , *($1, 2, $2) , -(x, 1, $3) , /($3, 3, $4))"

    for input, expected in inputs {
        reader := strings.Reader{s = input}
        stream := strings.reader_to_stream(&reader)

        p := parser.init(parser.Source{stream = stream, lines = parser.source_lines(input, allocator)}, allocator)
        c := compiler.Compiler{program = parser.parse(&p), next_temp_id = 1}
        compiler.normalize(&c)

        actual := strings.builder_make(allocator = allocator)
        for rule, i in c.program.rules {
            if i > 0 { strings.write_byte(&actual, '\n') }
            strings.write_string(&actual, rule_to_string(allocator, rule))
        }
        testing.expect_value(t, strings.to_string(actual), expected)
    }
}

@(test)
test_normalized_locations :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    input := "decl bar(x:Int, y:Int)\ndef foo(x): bar(x + 1), (baz(x) ; qux(x))"
    reader := strings.Reader{s = input}
    source := parser.Source{stream = strings.reader_to_stream(&reader), lines = parser.source_lines(input, allocator)}
    p := parser.init(source, allocator)
    c := compiler.Compiler{program = parser.parse(&p), next_temp_id = 1}
    testing.expect_value(t, len(p.diagnostics), 0)
    original := c.program.rules[0].body
    call := original.args[0]
    arithmetic := call.args[0]

    compiler.normalize(&c)
    testing.expect_value(t, len(c.program.rules), 2)
    for rule in c.program.rules {
        body := rule.body
        testing.expect_value(t, body.first_token.range, original.first_token.range)
        testing.expect_value(t, body.last_token.range, original.last_token.range)
        testing.expect_value(t, body.args[0].first_token.range, call.first_token.range)
        testing.expect_value(t, body.args[0].last_token.range, call.last_token.range)
        generated := [?]parser.Expr{body.args[0].args[0], body.args[1]}
        for expr in generated {
            testing.expect_value(t, expr.first_token.range, arithmetic.first_token.range)
            testing.expect_value(t, expr.last_token.range, arithmetic.last_token.range)
        }
    }
}

@(test)
test_normalized_rule_ids :: proc(t: ^testing.T) {
    arena: vmem.Arena
    err := vmem.arena_init_growing(&arena)
    assert(err == nil)
    defer vmem.arena_destroy(&arena)
    allocator := vmem.arena_allocator(&arena)

    input := `def first(x): a(x) ; b(x)
def second(x): c(x), d(x)
def third(x): (a(x) ; b(x)), (c(x) ; d(x))`
    reader := strings.Reader{s = input}
    source := parser.Source{stream = strings.reader_to_stream(&reader), lines = parser.source_lines(input, allocator)}
    p := parser.init(source, allocator)
    c := compiler.Compiler{program = parser.parse(&p), next_temp_id = 1}
    testing.expect_value(t, len(p.diagnostics), 0)

    compiler.normalize(&c)
    expected := [?]int{1, 1, 2, 3, 3, 3, 3}
    testing.expect_value(t, len(c.program.rules), len(expected))
    for rule, i in c.program.rules {
        if i >= len(expected) { break }
        testing.expect_value(t, rule.id, i + 1)
        testing.expect_value(t, rule.original_id, expected[i])
    }
}

@(test)
test_normalize_product_overflow :: proc(t: ^testing.T) {
    allocator := context.temp_allocator
    input := strings.concatenate({"def foo(x): base(x)", strings.repeat(", (a(x) ; b(x))", 8 * size_of(int), allocator)}, allocator)
    reader := strings.Reader{s = input}
    source := parser.Source{stream = strings.reader_to_stream(&reader), lines = parser.source_lines(input, allocator)}
    p := parser.init(source, allocator)
    c := compiler.Compiler{program = parser.parse(&p), next_temp_id = 1}
    defer delete(c.diagnostics)
    testing.expect_value(t, len(p.diagnostics), 0)
    if len(p.diagnostics) > 0 { return }
    compiler.normalize(&c)
    testing.expect_value(t, len(c.diagnostics), 1)
    if len(c.diagnostics) > 0 {
        testing.expect(t, strings.contains(c.diagnostics[0].message, "Too many combinations"))
    }
}
