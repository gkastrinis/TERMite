package compiler

import "core:testing"
import parser "../parser"

@(test)
test_normalized_rule_shape :: proc(t: ^testing.T) {
    allocator := context.temp_allocator
    x := Expr{kind = .Var, op = "x"}
    n := Expr{kind = .Int, op = "1"}
    s := Expr{kind = .Str, op = "hello"}
    a := parser.make_expr(allocator, .Atom, "a", x, n)
    b := parser.make_expr(allocator, .Atom, "b", s)
    conjunction := parser.make_expr(allocator, .And, ",", a, b)
    rule := Rule{head = make([dynamic]Expr, 0, 2, allocator), body = a}
    append(&rule.head, a, b)
    testing.expect(t, is_normalized_rule(rule))
    rule.body = conjunction
    testing.expect(t, is_normalized_rule(rule))

    invalid_atoms := [?]Expr{
        x, n, s,
        parser.make_expr(allocator, .Or, ";", a, b),
        parser.make_expr(allocator, .Atom, "p", a),
        parser.make_expr(allocator, .Atom, "p", parser.make_expr(allocator, .Unary, "--", x)),
        parser.make_expr(allocator, .Atom, "p", parser.make_expr(allocator, .Binary, "+", x, n)),
    }
    for invalid in invalid_atoms {
        rule.body = invalid
        testing.expect(t, !is_normalized_rule(rule))
        rule.body = parser.make_expr(allocator, .And, ",", a, invalid)
        testing.expect(t, !is_normalized_rule(rule))
        rule.body = a
        rule.head[1] = invalid
        testing.expect(t, !is_normalized_rule(rule))
        rule.head[1] = b
    }
    rule.body = parser.make_expr(allocator, .And, ",", a, conjunction)
    testing.expect(t, !is_normalized_rule(rule))
    rule.body = a
    rule.head[1] = conjunction
    testing.expect(t, !is_normalized_rule(rule))
}
