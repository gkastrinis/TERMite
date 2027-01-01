package parser

import "core:fmt"
import "core:mem"

import tokenizer "../tokenizer"

@private
Token :: tokenizer.Token
@private
TK :: tokenizer.Token_Kind

@private
ARITHMETIC_PREC :: 4
@private
UNARY_PREC :: 6
@private
NO_PRECEDENCE :: -42

Parser :: struct {
    source: Source,
    allocator: mem.Allocator,

    tok: tokenizer.Tokenizer,
    has_lookahead: bool,
    lookahead: Token,

    next_rule_id: int,

    diagnostics: [dynamic]Diagnostic,
}

@private
Operand_Mode :: enum {
    Any,
    Atom_Only,
    No_Atom,
    Head_Argument,
}

init :: proc(source: Source, allocator: mem.Allocator) -> Parser {
    return Parser{
        source = source,
        allocator = allocator,
        tok = tokenizer.init(source.stream, allocator),
        diagnostics = make([dynamic]Diagnostic, 0, 0, allocator),
    }
}

parse :: proc(parser: ^Parser) -> Program {
    program := Program{
        allocator = parser.allocator,
        relations = make(map[string]Relation, parser.allocator),
        rules = make([dynamic]Rule, 0, 4, parser.allocator),
    }
    for {
        t := next_token(parser)
        #partial switch t.kind {
        case .End_Of_File:
            return program
        case .Decl:
            if !parse_decl(parser, &program, t) {
                synchronize(parser)
            }
        case .Def:
            if !parse_rule(parser, &program, t) {
                synchronize(parser)
            }
        case .Error:
            report_lexer_error(parser, t)
            synchronize(parser)
        case:
            record_diagnostic(parser, Diagnostic{
                message = "Expected def or decl",
                primary = t.range,
            })
            synchronize(parser)
        }
    }
}

@private
parse_decl :: proc(parser: ^Parser, program: ^Program, keyword: Token) -> bool {
    diag := Diagnostic{message = "Expected relation name", primary = expected_range(parser, keyword, {.Left_Paren})}
    t := expect_token(parser, .Identifier, diag) or_return
    if previous, exists := program.relations[t.value]; exists {
        pos := previous.declared_at
        record_diagnostic(parser, Diagnostic{
            message = "Relation already declared",
            primary = t.range,
            hint = fmt.aprintf("Previously declared at (%v:%v)", pos.row, pos.col, allocator = parser.allocator)
        })
        return false
    }

    rel := Relation{name = t.value, declared_at = t.range.start, arity = 0}
    rel.fields = make([dynamic]string, 0, 0, program.allocator)
    rel.types = make([dynamic]Type, 0, 0, program.allocator)

    diag = Diagnostic{message = "Expected '('", primary = after(parser, t)}
    t = expect_token(parser, .Left_Paren, diag) or_return
    for peek_token(parser).kind != .Right_Paren {
        if rel.arity > 0 {
            diag = Diagnostic{message = "Expected ',' or ')'", primary = after(parser, t)}
            t = expect_token(parser, .Comma, diag) or_return
        }
        diag = Diagnostic{message = "Expected field name", primary = expected_range(parser, t, {.Colon, .Right_Paren})}
        name := expect_token(parser, .Identifier, diag) or_return
        diag = Diagnostic{message = "Expected ':'", primary = expected_range(parser, name, {.Identifier})}
        t = expect_token(parser, .Colon, diag) or_return
        diag = Diagnostic{message = "Expected field type", primary = expected_range(parser, t, {.Comma, .Right_Paren})}
        t = expect_token(parser, .Identifier, diag) or_return

        append(&rel.fields, name.value)
        append(&rel.types, str_to_type(t.value))
        rel.arity += 1
    }
    next_token(parser)
    program.relations[rel.name] = rel
    return true
}

@private
parse_rule :: proc(parser: ^Parser, program: ^Program, keyword: Token) -> bool {
    rule := Rule{id = parser.next_rule_id + 1}
    rule.head = make([dynamic]Expr, 0, 1, parser.allocator)
    anchor := keyword
    for {
        diag := Diagnostic{message = "Expected relation", primary = after(parser, anchor)}
        atom := parse_operand(parser, .Atom_Only, diag) or_return
        append(&rule.head, atom)
        anchor = atom.last_token
        if peek_token(parser).kind != .Comma { break }
        anchor = next_token(parser)
    }
    diag := Diagnostic{message = "Expected ':'", primary = expected_range(parser, anchor,
        {.Int, .Str, .Identifier, .Left_Paren, .Minus, .True, .False})}
    t := expect_token(parser, .Colon, diag) or_return
    diag = Diagnostic{message = "Expected rule body", primary = after(parser, t)}
    rule.body = parse_expr(parser, 0, .Any, diag) or_return
    parser.next_rule_id = rule.id
    append(&program.rules, rule)
    return true
}

@private
parse_expr :: proc(
    parser: ^Parser,
    min_prec: int,
    mode: Operand_Mode,
    diagnostic: Diagnostic,
) -> (expr: Expr, ok: bool) {
    lhs := parse_operand(parser, mode, diagnostic) or_return
    return parse_expr_rhs(parser, lhs, min_prec, mode)
}

@private
parse_operand :: proc(
    parser: ^Parser,
    mode: Operand_Mode,
    diagnostic: Diagnostic,
) -> (expr: Expr, ok: bool) {
    t := peek_token(parser)
    if t.kind == .Error {
        report_lexer_error(parser, t)
        return {}, false
    }
    if mode == .Atom_Only && t.kind != .Identifier && t.kind != .True && t.kind != .False {
        diag := diagnostic
        if !is_top_level_token(t) { diag.primary = t.range }
        record_diagnostic(parser, diag)
        return {}, false
    }
    if is_top_level_token(t) || t.kind == .Right_Paren {
        record_diagnostic(parser, diagnostic)
        return {}, false
    }
    next_token(parser)
    #partial switch t.kind {
    case .Int:
        e := Expr{kind = .Int, op = t.value, first_token = t, last_token = t}
        return e, true
    case .Str:
        e := Expr{kind = .Str, op = t.value, first_token = t, last_token = t}
        return e, true

    case .Identifier:
        if mode != .Atom_Only && peek_token(parser).kind != .Left_Paren {
            return Expr{kind = .Var, op = t.value, first_token = t, last_token = t}, true
        }
        if mode == .No_Atom || mode == .Head_Argument {
            record_diagnostic(parser, Diagnostic{
                message = "Unexpected nested atom",
                primary = t.range,
            })
            return {}, false
        }
        diag := Diagnostic{message = "Expected '('", primary = after(parser, t)}
        anchor := expect_token(parser, .Left_Paren, diag) or_return
        atom := make_expr(parser.allocator, .Atom, t.value)
        arg_mode: Operand_Mode = mode == .Atom_Only ? .Head_Argument : .No_Atom
        for peek_token(parser).kind != .Right_Paren {
            if len(atom.args) > 0 {
                last := atom.args[len(atom.args) - 1].last_token
                diag = Diagnostic{message = "Expected ',' or ')'", primary = after(parser, last)}
                anchor = expect_token(parser, .Comma, diag) or_return
            }
            diag = Diagnostic{
                message = "Expected expression after '%v'",
                argument = anchor.value,
                primary = after(parser, anchor),
            }
            e := parse_expr(parser, ARITHMETIC_PREC, arg_mode, diag) or_return
            append(&atom.args, e)
        }
        atom.first_token, atom.last_token = t, next_token(parser)
        return atom, true

    case .Left_Paren:
        diag := Diagnostic{message = "Expected expression after '('", primary = after(parser, t)}
        e := parse_expr(parser, 0, mode, diag) or_return
        diag = Diagnostic{message = "Expected ')'", primary = after(parser, e.last_token)}
        t2 := expect_token(parser, .Right_Paren, diag) or_return
        e.first_token, e.last_token = t, t2
        return e, true

    case .Minus:
        diag := Diagnostic{message = "Expected expression after '-'", primary = t.range}
        // The precedence level of the unary minus
        base := parse_expr(parser, UNARY_PREC + 1, mode, diag) or_return
        e := make_expr(parser.allocator, .Unary, "--", base)
        e.first_token, e.last_token = t, base.last_token
        return e, true

    case .True, .False:
        if mode == .Head_Argument {
            record_diagnostic(parser, Diagnostic{
                message = "'%v' is only allowed in a rule body",
                argument = t.value,
                primary = t.range,
            })
            return {}, false
        }
        if mode == .Atom_Only || peek_token(parser).kind == .Left_Paren {
            record_diagnostic(parser, Diagnostic{
                message = "Cannot use '%v' as a relation name",
                argument = t.value,
                primary = t.range,
            })
            return {}, false
        }
        op := t.kind == .True ? "$true" : "$false"
        return Expr{kind = .Atom, op = op, first_token = t, last_token = t}, true

    case:
        record_diagnostic(parser, Diagnostic{
            message = fmt.aprintf("Unexpected '%v'", t.value, allocator = parser.allocator),
            primary = t.range,
        })
        return {}, false
    }
}

@private
parse_expr_rhs :: proc(
    parser: ^Parser,
    lhs_: Expr,
    min_prec: int,
    mode: Operand_Mode,
) -> (expr: Expr, ok: bool) {
    lhs := lhs_
    non_assoc_found := false
    lookahead := peek_token(parser)
    for {
        lookahead_prec := precedence(lookahead)
        if !((is_non_associative(lookahead) && lookahead_prec > min_prec) || lookahead_prec >= min_prec ) {
            return lhs, true
        }
        if non_assoc_found && is_non_associative(lookahead) {
            record_diagnostic(parser, Diagnostic{
                message = "Unsupported comparison chaining",
                primary = lookahead.range,
                secondary = lhs.first_token.range,
                hint = "Separate the comparisons with a comma, as in x < y, y < z.",
            })
            return {}, false
        }
        if is_non_associative(lookahead) { non_assoc_found = true }

        op := next_token(parser)
        diag := Diagnostic{
            message = "Expected expression after '%v'",
            argument = op.value,
            primary = op.range,
            secondary = lhs.first_token.range
        }
        rhs := parse_operand(parser, mode, diag) or_return
        lookahead = peek_token(parser)
        for {
            op_prec := precedence(op)
            lookahead_prec = precedence(lookahead)
            if !((is_right_associative(lookahead) && lookahead_prec == op_prec) || lookahead_prec > op_prec) {
                break
            }
            new_prec := op_prec + (lookahead_prec > op_prec ? 1 : 0)
            rhs = parse_expr_rhs(parser, rhs, new_prec, mode) or_return
            lookahead = peek_token(parser)
        }

        // Flatten And, Or
        kind := to_expr_kind(op)
        if (lhs.kind == .And || lhs.kind == .Or) && lhs.kind == kind {
            append(&lhs.args, rhs)
            lhs.last_token = rhs.last_token
        } else {
            old_lhs := lhs
            lhs = make_expr(parser.allocator, kind, op.value, lhs, rhs)
            lhs.first_token, lhs.last_token = old_lhs.first_token, rhs.last_token
        }
    }
    return lhs, true
}

@private
is_non_associative :: proc(t: Token) -> bool {
    #partial switch t.kind {
    case .Equal, .Not_Equal, .Less_Than, .Less_Than_Or_Equal, .Greater_Than, .Greater_Than_Or_Equal:
        return true
    case:
        return false
    }
}

@private
is_right_associative :: proc(t: Token) -> bool {
    return t.kind == .Power
}

@private
precedence :: proc(t: Token) -> int {
    #partial switch t.kind {
    case .Semicolon:
        return 1
    case .Comma:
        return 2
    case .Equal, .Not_Equal, .Less_Than, .Less_Than_Or_Equal, .Greater_Than, .Greater_Than_Or_Equal:
        return 3
    case .Plus, .Minus:
        return 4
    case .Multiply, .Divide, .Modulo:
        return 5
    // Unary minus is at 6
    case .Power:
        return 7
    case:
        return NO_PRECEDENCE
    }
}

@private
peek_token :: proc(parser: ^Parser) -> Token {
    if !parser.has_lookahead {
        parser.lookahead = next_token(parser)
        parser.has_lookahead = true
    }
    return parser.lookahead
}

@private
next_token :: proc(parser: ^Parser) -> Token {
    if parser.has_lookahead {
        parser.has_lookahead = false
        return parser.lookahead
    }
    t := tokenizer.next_token(&parser.tok)
    if t.error_kind == .Stream_Error {
        record_diagnostic(parser, Diagnostic{
            kind = .Input,
            message = fmt.aprintf("Failed to read source (%v)", t.stream_error, allocator = parser.allocator),
            primary = token_end(t),
        })
    }
    return t
}

// Keep the next declaration or rule available for the top-level loop.
@private
synchronize :: proc(parser: ^Parser) {
    for !is_top_level_token(peek_token(parser)) {
        next_token(parser)
    }
}

@private
expect_token :: proc(parser: ^Parser, kind: TK, diag: Diagnostic) -> (Token, bool) {
    t := peek_token(parser)
    if t.kind == kind { return next_token(parser), true }
    if t.kind == .Error {
        report_lexer_error(parser, t)
    } else {
        record_diagnostic(parser, diag)
    }
    return {}, false
}

@private
token_end :: proc(t: Token) -> tokenizer.Range {
    return {start = t.range.stop, stop = t.range.stop}
}

@private
after :: proc(parser: ^Parser, t: Token) -> tokenizer.Range {
    stop := t.range.stop
    row := int(stop.row) - 1
    if row >= 0 && row < len(parser.source.lines) {
        line := parser.source.lines[row]
        i := stop.offset - line.offset
        if i >= 0 && i < len(line.text) && line.text[i] != ' ' && line.text[i] != '\t' {
            return t.range
        }
    }
    return token_end(t)
}

// If the next token can follow the missing one, mark the insertion site.
@private
expected_range :: proc(parser: ^Parser, anchor: Token, following: bit_set[TK]) -> tokenizer.Range {
    t := peek_token(parser)
    if is_top_level_token(t) || t.kind in following { return after(parser, anchor) }
    return t.range
}

@private
is_top_level_token :: proc(t: Token) -> bool {
    #partial switch t.kind {
    case .Decl, .Def, .End_Of_File:
        return true
    case:
        return false
    }
}

@private
report_lexer_error :: proc(parser: ^Parser, t: Token) {
    assert(t.kind == .Error && t.error_kind != .None)
    message: string
    #partial switch t.error_kind {
    case .Stream_Error: return // Already reported by next_token.
    case .Unexpected_Character: message = "Unexpected character"
    case .Invalid_Identifier:   message = "Invalid identifier"
    case .Invalid_Integer:      message = "Invalid integer"
    case .Unterminated_String:  message = "Unterminated string literal"
    case .Invalid_UTF8:         message = "Invalid UTF-8"
    case .Incomplete_Operator:  message = "Expected '=' after '!'"
    }
    quoted :: bit_set[tokenizer.Error_Kind]{
        .Unexpected_Character, .Invalid_Identifier, .Invalid_Integer
    }
    if t.error_kind in quoted {
        if line, lo, hi, ok := diagnostic_span(parser.source, t.range); ok {
            message = fmt.aprintf("%s %q", message, line[lo:hi], allocator = parser.allocator)
        }
    }
    record_diagnostic(parser, Diagnostic{message = message, primary = t.range})
}
