package compiler

import "core:fmt"
import "core:slice"
import "core:strings"

import tokenizer "../tokenizer"
import parser "../parser"
import theme "../theme"

@private
Range :: tokenizer.Range

@private
Type :: parser.Type

@private
Field_Key :: struct {
    rel: string,
    idx: int,
}

@private
INT_REPR :: "0"
@private
STR_REPR :: ""

@private
resolve_relations :: proc(c: ^Compiler) -> bool {
    for rule in c.program.rules {
        for atom in rule.head {
            arity := len(atom.args)
            if rel, exists := c.program.relations[atom.op]; exists {
                if rel.arity != arity {
                    arity_mismatch_error(c, atom, rel, is_redeclaration = true)
                }
                continue
            }

            rel := Relation{name = atom.op, arity = arity}
            rel.fields = make([dynamic]string, arity, c.program.allocator)
            rel.types = make([dynamic]Type, arity, c.program.allocator)
            for &t in rel.types { t = .Any }
            c.program.relations[atom.op] = rel
        }
    }

    // A body can reference a relation defined by a later rule.
    for rule in c.program.rules {
        single := [1]Expr{rule.body}
        atoms := single[:]
        if rule.body.kind == .And { atoms = rule.body.args[:] }
        for atom in atoms {
            rel, exists := c.program.relations[atom.op]
            if exists && rel.arity != len(atom.args) {
                arity_mismatch_error(c, atom, rel, is_redeclaration = false)
            }
        }
    }
    return len(c.diagnostics) == 0
}

// Runs after normalization.
@private
infer_types :: proc(c: ^Compiler) {
    if !resolve_relations(c) { return }

    for rule in c.program.rules {
        nodes := make([dynamic]Type_Node)
        field_to_node := make(map[Field_Key]int)
        val_to_node := make(map[string]int)
        defer delete(nodes)
        defer delete(field_to_node)
        defer delete(val_to_node)

        for atom in rule.head {
            for arg, i in atom.args {
                f_key := Field_Key{atom.op, i}
                field_repr, f_exists := field_to_node[f_key]
                if !f_exists {
                    field_repr = uf_make_node(&nodes)
                    field_to_node[f_key] = field_repr
                }
                val_repr := uf_add_value(&nodes, &val_to_node, arg)
                uf_union(nodes[:], field_repr, val_repr)
            }
        }
        uf_add_values(&nodes, &val_to_node, rule.body)

        single := [1]Expr{rule.body}
        atoms := single[:]
        if rule.body.kind == .And { atoms = rule.body.args[:] }
        for atom in atoms {
            constrain_nodes(c, nodes[:], &val_to_node, atom)
        }

        if c.debug {
            fmt.printf("Rule #%d (%s)\n", rule.id, rule.head[0].op)
            print_type_nodes(nodes[:], val_to_node, field_to_node)
        }
    }
}

////////////////////////////////////////////////////////////////////////////////////////////

Type_Node :: struct {
    parent: int,
    size: int,
    t: Type,
}

uf_make_node :: proc(nodes: ^[dynamic]Type_Node, t: Type = .Any) -> int {
    id := len(nodes)
    append(nodes, Type_Node{parent = id, size = 1, t = t})
    return id
}

uf_find :: proc(nodes: []Type_Node, id: int) -> int {
    if nodes[id].parent != id {
        nodes[id].parent = uf_find(nodes, nodes[id].parent)
    }
    return nodes[id].parent
}

uf_union :: proc(nodes: []Type_Node, a, b: int) -> int {
    a_repr := uf_find(nodes, a)
    b_repr := uf_find(nodes, b)
    if a_repr == b_repr { return a_repr }

    if nodes[a_repr].size < nodes[b_repr].size {
        a_repr, b_repr = b_repr, a_repr
    }

    nodes[b_repr].parent = a_repr
    nodes[a_repr].size += nodes[b_repr].size

    return a_repr
}

uf_add_values :: proc(nodes: ^[dynamic]Type_Node, val_to_node: ^map[string]int, e: Expr) {
    #partial switch e.kind {
    case .And:
        for arg in e.args { uf_add_values(nodes, val_to_node, arg) }
    case .Atom:
        for arg in e.args { uf_add_value(nodes, val_to_node, arg) }
    case:
        panic("Unexpected")
    }
}

uf_add_value :: proc(
    nodes: ^[dynamic]Type_Node,
    val_to_node: ^map[string]int,
    e: Expr
) -> int {
    #partial switch e.kind {
    case .Int, .Str, .Var:
        val := expr_to_val(e)
        repr, exists := val_to_node[val]
        if !exists {
            repr = uf_make_node(nodes)
            val_to_node[val] = repr
        }
        t := expr_to_type(e)
        if t != .Any {
            assert(nodes[repr].t == .Any || nodes[repr].t == t)
            nodes[repr].t = t
        }
        return repr
    case:
        panic("Unexpected")
    }
}

////////////////////////////////////////////////////////////////////////////////////////////

@private
expr_range :: proc(e: Expr) -> Range {
    return {e.first_token.range.start, e.last_token.range.stop}
}

@private
t_desc :: proc(t: Type) -> string {
    switch t {
    case .Int: return "an integer"
    case .Str: return "a string"
    case .Any, .Error: panic("Unexpected")
    }
    unreachable()
}

@private
arity_mismatch_error :: proc(c: ^Compiler, atom: Expr, rel: Relation, is_redeclaration: bool) {
    d := parser.Diagnostic{
        kind = .Compile,
        message = fmt.aprintf(
            "Relation '%s' expects " + theme.EXPECTED + "%d" + theme.RESET +
                " arguments, got " + theme.ERROR + "%d" + theme.RESET,
            atom.op, rel.arity, len(atom.args), allocator = c.program.allocator,
        ),
        primary = atom.first_token.range,
    }
    if rel.declared_at.row > 0 {
        hint_label := is_redeclaration ? "Previously declared at" : "Declared at"
        d.hint = fmt.aprintf(
            "%s (%v:%v)", hint_label,
            rel.declared_at.row, rel.declared_at.col, allocator = c.program.allocator,
        )
    } else {
        hint := strings.builder_make(allocator = c.program.allocator)
        strings.write_string(&hint, "Arity inferred from rules at")
        rules := c.original_rules
        if rules == nil { rules = c.program.rules }
        for rule in rules {
            for head in rule.head {
                pos := head.first_token.range.start
                if is_redeclaration && pos.offset >= atom.first_token.range.start.offset { break }
                if head.op == rel.name && len(head.args) == rel.arity {
                    fmt.sbprintf(&hint, " (%v:%v)", pos.row, pos.col)
                    break
                }
            }
        }
        d.hint = strings.to_string(hint)
    }
    append(&c.diagnostics, d)
}

@private
report_type_mismatch :: proc(
    c: ^Compiler,
    rel_name: string,
    i: int,
    arg: Expr,
    prev_t: Type,
    next_t: Type,
) {
    message := fmt.aprintf(
        "Relation '%s' expects argument %d to be " + theme.EXPECTED + "%s" + theme.RESET +
            ", got " + theme.ERROR + "%s" + theme.RESET,
        rel_name, i+1, t_desc(prev_t), t_desc(next_t), allocator = c.program.allocator,
    )
    d := parser.Diagnostic{kind = .Compile, message = message, primary = arg.first_token.range}
    // if rel.declared_at.row > 0 {
    //     d.hint = fmt.aprintf(
    //         "Declared at (%v:%v)",
    //         rel.declared_at.row, rel.declared_at.col, allocator = c.program.allocator,
    //     )
    // }
    append(&c.diagnostics, d)
}

@private
arithmetic_error :: proc(c: ^Compiler, op: string, t: Type, r1, r2: Range) {
    append(&c.diagnostics, parser.Diagnostic{
        kind = .Compile,
        message = fmt.aprintf(
            "'%s' expects %v%s%v, got %v%s%v",
            op == "--" ? "Unary minus" : op,
            theme.EXPECTED, t_desc(.Int), theme.RESET,
            theme.ERROR, t_desc(t), theme.RESET
        ),
        primary = r1,
        secondary = r2,
    })
}

@private
comparison_error :: proc(c: ^Compiler, op: string, t1, t2: Type, r: Range) {
    append(&c.diagnostics, parser.Diagnostic{
        kind = .Compile,
        message = fmt.aprintf(
            "%s requires matching types. Got %v%s%v and %v%s%v",
            op == "=" ? "Equality" : "Comparison",
            theme.ERROR, t_desc(t1), theme.RESET,
            theme.ERROR, t_desc(t2), theme.RESET
        ),
        primary = r,
    })
}

////////////////////////////////////////////////////////////////////////////////////////////

constrain_nodes :: proc(c: ^Compiler, nodes: []Type_Node, val_to_node: ^map[string]int, e: Expr) {
    assert(e.kind == .Atom)

    if slice.contains([]string{"+", "-", "*", "/", "%", "^"}, e.op) {
        val0 := expr_to_val(e.args[0])
        val1 := expr_to_val(e.args[1])
        val2 := expr_to_val(e.args[2])
        node0, node1, node2 := val_to_node[val0], val_to_node[val1], val_to_node[val2]
        repr0 := uf_find(nodes, node0)
        repr1 := uf_find(nodes, node1)
        repr2 := uf_find(nodes, node2)
        t0, t1, t2 := nodes[repr0].t, nodes[repr1].t, nodes[repr2].t

        before := len(c.diagnostics)
        r2 := Range{e.args[0].first_token.range.start, e.args[1].last_token.range.stop}
        if narrow_types(t0, .Int) == .Error {
            arithmetic_error(c, e.op, t0, expr_range(e.args[0]), r2)
        }
        if narrow_types(t1, .Int) == .Error {
            arithmetic_error(c, e.op, t1, expr_range(e.args[1]), r2)
        }
        if narrow_types(t2, .Int) == .Error {
            comparison_error(c, "=", .Int, t2, expr_range(e))
        }
        if len(c.diagnostics) > before { return }

        new_repr := uf_union(nodes, node0, node1)
        new_repr = uf_union(nodes, new_repr, node2)
        nodes[new_repr].t = .Int

    } else if e.op == "--" {
        assert(len(e.args) == 2 && e.args[1].kind == .Var)

        val0 := expr_to_val(e.args[0])
        val1 := expr_to_val(e.args[1])
        node0, node1 := val_to_node[val0], val_to_node[val1]
        repr0 := uf_find(nodes, node0)
        repr1 := uf_find(nodes, node1)
        t0, t1 := nodes[repr0].t, nodes[repr1].t

        before := len(c.diagnostics)
        r2 := Range{e.args[0].first_token.range.start, e.args[0].last_token.range.stop}
        if narrow_types(t0, .Int) == .Error {
            arithmetic_error(c, "--", t0, expr_range(e.args[0]), r2)
        }
        if narrow_types(t1, .Int) == .Error {
            comparison_error(c, "=", .Int, t1, expr_range(e))
        }
        if len(c.diagnostics) > before { return }

        new_repr := uf_union(nodes, node0, node1)
        nodes[new_repr].t = .Int

    } else if slice.contains([]string{"=", "!=", "<", "<=", ">", ">="}, e.op) {
        val0, val1 := expr_to_val(e.args[0]), expr_to_val(e.args[1])
        node0, node1 := val_to_node[val0], val_to_node[val1]
        repr0, repr1 := uf_find(nodes, node0), uf_find(nodes, node1)

        t0, t1 := nodes[repr0].t, nodes[repr1].t
        t := narrow_types(t0, t1)
        if t == .Error {
            comparison_error(c, e.op, t0, t1, expr_range(e))
            return
        }
        new_repr := uf_union(nodes, node0, node1)
        nodes[new_repr].t = t

    } else if !slice.contains([]string{"$true", "$false"}, e.op) {
        rel, exists := c.program.relations[e.op]
        if !exists { return }
        for arg, i in e.args {
            val := expr_to_val(arg)
            node := val_to_node[val]
            repr := uf_find(nodes, node)

            act_t, exp_t := nodes[repr].t, rel.types[i]
            next_t := narrow_types(act_t, exp_t)
            if next_t == .Error {
                report_type_mismatch(c, rel.name, i, arg, exp_t, act_t)
                return
            }
            nodes[repr].t = next_t
        }
    }
}

@private
print_type_nodes :: proc(nodes: []Type_Node, val_to_node: map[string]int, field_to_node: map[Field_Key]int) {
    names := make([]string, len(nodes))
    defer delete(names)
    for key, id in val_to_node {
        names[id] = key
    }

    for key, id in field_to_node {
        names[id] = fmt.tprintf("%s[%d]", key.rel, key.idx)
    }

    fmt.println("  ID  Parent  Type  Variable / Field")
    for node, id in nodes {
        fmt.printf("%4d  " + theme.DEBUG_LOOKUP + "%6d" + theme.RESET + "  " +
                   theme.DEBUG_OP + "%-4v  %s" + theme.RESET + "\n",
                   id, node.parent, node.t, names[id])
    }
}

@private
narrow_types :: proc(t0, t1: Type) -> Type {
    if t0 == t1 { return t0 }
    if t0 == .Any && t1 != .Any { return t1 }
    if t1 == .Any && t0 != .Any { return t0 }
    return .Error
}

@private
expr_to_val :: proc(e: Expr) -> string {
    #partial switch e.kind {
    case .Var: return e.op
    case .Int: return INT_REPR
    case .Str: return STR_REPR
    case: panic("Unexpected")
    }
}

@private
expr_to_type :: proc(e: Expr) -> Type {
    #partial switch e.kind {
    case .Var: return .Any
    case .Int: return .Int
    case .Str: return .Str
    case: panic("Unexpected")
    }
}
