package parser

import "core:fmt"
import "core:io"
import "core:mem"
import "core:os"
import "core:strings"

import tokenizer "../tokenizer"
import theme "../theme"

@private
Token :: tokenizer.Token
@private
TK :: tokenizer.Token_Kind

Source_Line :: struct {
    text: string,
    offset: int,
}

Source :: struct {
    name: string,
    lines: []Source_Line,
    stream: io.Stream,
    _reader: ^strings.Reader,
}

Parser :: struct {
    source: Source,
    allocator: mem.Allocator,

    tok: tokenizer.Tokenizer,
    has_lookahead: bool,
    lookahead: Token,

    next_rule_id: u16,
    error_count: int,
}

// Keep diagnostic lines aligned with tokenizer rows without changing string literals.
source_lines :: proc(text: string, allocator: mem.Allocator) -> []Source_Line {
    lines := make([dynamic]Source_Line, allocator)
    start := 0
    for i := 0; i < len(text); i += 1 {
        if text[i] != '\r' && text[i] != '\n' { continue }
        append(&lines, Source_Line{text[start:i], start})
        if text[i] == '\r' && i+1 < len(text) && text[i+1] == '\n' { i += 1 }
        start = i+1
    }
    append(&lines, Source_Line{text[start:], start})
    return lines[:]
}

parse_source :: proc(path: string, allocator: mem.Allocator) -> (Source, bool) {
    source_bytes, err := os.read_entire_file(path, allocator)
    if err != nil {
        fmt.eprintln("could not read file:", path, err)
        return {}, false
    }
    source_text := string(source_bytes)
    reader := new(strings.Reader, allocator)
    strings.reader_init(reader, source_text)

    return Source{
        name = path,
        lines = source_lines(source_text, allocator),
        stream = strings.reader_to_stream(reader),
        _reader = reader,
    }, true
}

init :: proc(source: Source, allocator: mem.Allocator) -> Parser {
    return Parser {
        source = source,
        allocator = allocator,
        tok = tokenizer.init(source.stream, allocator),
        has_lookahead = false,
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
            if !parse_decl(parser, &program) {
                synchronize(parser)
            }
        case .Def:
            if !parse_rule(parser, &program) {
                synchronize(parser)
            }
        case :
            report_parse_error(parser, t, "Expected def or decl")
            synchronize(parser)
        }
    }
}

@private
parse_expr :: proc(
    parser: ^Parser,
    min_prec: int = 0,
    mode: Operand_Mode = .Any
) -> (expr: Expr, ok: bool) {
    lhs := parse_operand(parser, mode) or_return
    return parse_expr_rhs(parser, lhs, min_prec, mode)
}

///////////////////////////////////////////////////////////////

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
        parser.error_count += 1
        pos := t.range.stop
        theme.print_error("Input error", fmt.tprintf(
            "%s%s%s(%v:%v)%s Failed to read source (%v)",
            theme.FILE, parser.source.name, theme.LOCATION, pos.row, pos.col,
            theme.RESET, t.stream_error,
        ))
    }
    return t
}

@private
is_top_level_token :: proc(t: Token) -> bool {
    #partial switch t.kind {
    case .Decl, .Def, .End_Of_File:
        return true
    case :
        return false
    }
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
ARITHMETIC_PREC :: 4
@private
UNARY_PREC :: 6
@private
NO_PRECEDENCE :: -42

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

///////////////////////////////////////////////////////////////

// Keep the next declaration or rule available for the top-level loop.
@private
synchronize :: proc(parser: ^Parser) {
    for !is_top_level_token(peek_token(parser)) {
        next_token(parser)
    }
}

@private
expect_token :: proc(parser: ^Parser, kind: TK, message: string) -> (Token, bool) {
    t := peek_token(parser)
    if t.kind == kind { return next_token(parser), true }
    report_parse_error(parser, t, message)
    return {}, false
}

@private
parse_decl :: proc(parser: ^Parser, program: ^Program) -> bool {
    t := expect_token(parser, .Identifier, "Expected relation name") or_return
    if previous, exists := program.relations[t.value]; exists {
        pos := previous.declared_at
        hint := fmt.tprintf("Previously declared at (%v:%v)", pos.row, pos.col)
        report_parse_error(parser, t, "Relation already declared", hint = hint)
        return false
    }

    rel := Relation{name = t.value, declared_at = t.range.start, arity = 0}
    rel.fields = make([dynamic]string, 0, 0, program.allocator)
    rel.types = make([dynamic]string, 0, 0, program.allocator)

    _ = expect_token(parser, .Left_Paren, "Expected '('") or_return
    for peek_token(parser).kind != .Right_Paren {
        if rel.arity > 0 {
            _ = expect_token(parser, .Comma, "Expected ',' or ')'") or_return
        }
        name := expect_token(parser, .Identifier, "Expected field name") or_return
        _ = expect_token(parser, .Colon, "Expected ':'") or_return
        t = expect_token(parser, .Identifier, "Expected field type") or_return

        append(&rel.fields, name.value)
        append(&rel.types, t.value)
        rel.arity += 1
    }
    next_token(parser)
    program.relations[rel.name] = rel
    return true
}

@private
parse_rule :: proc(parser: ^Parser, program: ^Program) -> bool {
    rule := Rule{id = parser.next_rule_id + 1}
    rule.head = make([dynamic]Expr, 0, 1, parser.allocator)
    for {
        atom := parse_operand(parser, .Atom_Only) or_return
        append(&rule.head, atom)
        t := peek_token(parser)
        if t.kind != .Comma { break }
        next_token(parser)
    }
    _ = expect_token(parser, .Colon, "Expected ':'") or_return
    rule.body = parse_expr(parser) or_return
    parser.next_rule_id = rule.id
    append(&program.rules, rule)
    return true
}

@private
Operand_Mode :: enum {
    Any,
    Atom_Only,
    No_Atom,
}

@private
parse_operand :: proc(parser: ^Parser, mode: Operand_Mode) -> (expr: Expr, ok: bool) {
    t := peek_token(parser)
    if t.kind == .Error {
        report_parse_error(parser, t)
        return {}, false
    }
    if is_top_level_token(t) {
        report_parse_error(parser, t, "Expected operand")
        return {}, false
    }
    if mode == .Atom_Only && t.kind != .Identifier && t.kind != .True && t.kind != .False {
        report_parse_error(parser, t, "Expected rule head")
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
        if mode == .No_Atom {
            report_parse_error(parser, t, "Unexpected nested atom")
            return {}, false
        }
        _ = expect_token(parser, .Left_Paren, "Expected '('") or_return
        atom := make_expr(parser.allocator, .Atom, t.value)
        for peek_token(parser).kind != .Right_Paren {
            if len(atom.args) > 0 {
                _ = expect_token(parser, .Comma, "Expected ',' or ')'") or_return
            }
            e := parse_expr(parser, ARITHMETIC_PREC, .No_Atom) or_return
            append(&atom.args, e)
        }
        atom.first_token, atom.last_token = t, next_token(parser)
        return atom, true

    case .Left_Paren:
        e := parse_expr(parser, 0, mode) or_return
        t2 := expect_token(parser, .Right_Paren, "Expected ')'") or_return
        e.first_token, e.last_token = t, t2
        return e, true

    case .Minus:
        // The precedence level of the unary minus
        base := parse_expr(parser, UNARY_PREC + 1, mode) or_return
        e := make_expr(parser.allocator, .Unary, "--", base)
        e.first_token, e.last_token = t, base.last_token
        return e, true

    case .True:
        return Expr{kind = .Atom, op = "$true", first_token = t, last_token = t}, true
    case .False:
        return Expr{kind = .Atom, op = "$false", first_token = t, last_token = t}, true

    case:
        report_parse_error(parser, t, "Unexpected symbol")
        return {}, false
    }
}

@private
parse_expr_rhs :: proc(
    parser: ^Parser,
    lhs_: Expr,
    min_prec: int,
    mode: Operand_Mode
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
            msg := "Unsupported comparison chaining"
            hint := "Break them up!"
            report_parse_error(parser, lookahead, msg, lhs.first_token.range, hint)
            return {}, false
        }
        if is_non_associative(lookahead) { non_assoc_found = true }

        op := next_token(parser)
        rhs := parse_operand(parser, mode) or_return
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
report_parse_error :: proc(
    parser: ^Parser,
    t: Token,
    msg: string="",
    info: tokenizer.Range={},
    hint: string=""
) {
    message := msg
    switch t.error_kind {
    case .None: assert(msg != "")
    case .Stream_Error: return // Already reported by next_token.
    case .Unexpected_Character: message = "Unexpected character"
    case .Invalid_Identifier:   message = "Invalid identifier"
    case .Invalid_Integer:      message = "Invalid integer"
    case .Unterminated_String:  message = "Unterminated string literal"
    case .Invalid_UTF8:         message = "Invalid UTF-8"
    case .Incomplete_Operator:  message = "Expected '=' after '!'"
    }
    quoted :: bit_set[tokenizer.Error_Kind]{.Unexpected_Character, .Invalid_Identifier, .Invalid_Integer}
    parser.error_count += 1
    first, last := t.range.start, t.range.stop
    row := int(first.row) - 1
    line: Source_Line
    has_span := row >= 0 && row < len(parser.source.lines) && first.row == last.row
    if has_span { line = parser.source.lines[row] }
    lo, hi := first.offset - line.offset, last.offset - line.offset
    has_span = has_span && lo >= 0 && hi >= lo && hi <= len(line.text)

    if has_span && t.error_kind in quoted {
        message = fmt.tprintf("%s %q", message, line.text[lo:hi])
    }
    buf: strings.Builder
    defer strings.builder_destroy(&buf)
    defer { theme.print_error("Syntax error", strings.to_string(buf)) }
    fmt.sbprintf(&buf, "%s%s%s(%v:%v)%s %s",
        theme.FILE, parser.source.name, theme.LOCATION, first.row, first.col, theme.RESET, message)

    if !has_span { return }
    fmt.sbprintf(&buf, "\n%s%s%s%s%s\n", line.text[:lo], theme.ERROR, line.text[lo:hi], theme.RESET, line.text[hi:])

    start, stop := int(first.col)-1, int(last.col)-1
    space_stop := start
    if info != (tokenizer.Range{}) {
        anchor := info.start
        if anchor.row == first.row && anchor.col > 0 && anchor.col < first.col {
            space_stop = int(anchor.col)-1
        }
    }
    for i in 0..< space_stop { fmt.sbprint(&buf, ' ') }
    fmt.sbprint(&buf, theme.ERROR)
    for i in space_stop..<start { fmt.sbprint(&buf, '~') }
    for i in start..<max(start+1, stop) { fmt.sbprint(&buf, '^') }
    fmt.sbprint(&buf, theme.RESET)

    if hint != "" { fmt.sbprintf(&buf, "\n%s%s%s", theme.HINT, hint, theme.RESET) }
}

