package report

import "core:strings"
import "core:testing"
import parser "../parser"

@(test)
snapshot_isolation :: proc(t: ^testing.T) {
    r: Report
    init(&r, parser.Source{name = "a&b.tr", lines = []parser.Source_Line{{"<script>", 0}}})
    defer destroy(&r)
    p := parser.Program{relations = make(map[string]parser.Relation)}
    defer delete(p.relations)
    fields: [dynamic]string
    types: [dynamic]parser.Type
    append(&fields, "x")
    append(&types, .Any)
    defer delete(fields)
    defer delete(types)
    p.relations["test"] = parser.Relation{name = "test", arity = 1, fields = fields, types = types}
    capture(&r, "Parsed", p, 0, 0)
    types[0] = .Int
    capture(&r, "Inferred", p, 0, 0)

    html := strings.to_string(r.body)
    testing.expect(t, strings.contains(html, "a&amp;b.tr"))
    testing.expect(t, strings.contains(html, "&lt;script&gt;"))
    testing.expect(t, !strings.contains(html, "<script>"))
    testing.expect(t, strings.count(html, "<em>Any</em>") == 1)
    testing.expect(t, strings.count(html, "<em>Int</em>") == 1)
}

@(test)
comparison_keys :: proc(t: ^testing.T) {
    r: Report
    init(&r, parser.Source{name = "split.tr"})
    defer destroy(&r)
    p: parser.Program
    defer delete(p.rules)
    append(&p.rules, parser.Rule{id = 1})
    capture(&r, "Parsed", p, 0, 0)
    p.rules[0].original_id = 1
    append(&p.rules, parser.Rule{id = 2, original_id = 1})
    capture(&r, "Normalize", p, 0, 0)

    html := strings.to_string(r.body)
    testing.expect(t, strings.count(html, `data-origin="1"`) == 3)
    testing.expect(t, strings.count(html, `href="#stage-1-rule-1"`) == 2)
}

@(test)
rule_body_layout :: proc(t: ^testing.T) {
    a := parser.Expr{kind = .Atom, op = "a"}
    b := parser.Expr{kind = .Atom, op = "b"}
    conjunction := parser.make_expr(context.allocator, .And, ",", a, b)
    defer delete(conjunction.args)
    union_expr := parser.make_expr(context.allocator, .Or, ";", conjunction, a)
    defer delete(union_expr.args)
    buf: strings.Builder
    defer strings.builder_destroy(&buf)
    render_expr(&buf, union_expr)
    testing.expect_value(t, strings.to_string(buf), `<strong>Union</strong>
    <b>a</b>()
    <b>b</b>()
    <strong>---------</strong>
    <b>a</b>()`)
}
