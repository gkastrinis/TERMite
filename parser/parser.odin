package parser

import "core:fmt"
import "core:io"
import "core:mem"
import "core:os"
import "core:strings"

import tokenizer "../tokenizer"
import terminal "../terminal"

clr :: terminal

@private
Token :: tokenizer.Token
@private
TK :: tokenizer.Token_Kind
@private
T_Range :: tokenizer.Range

Source :: struct {
    name: string,
    lines: []string,
    stream: io.Stream,
    failed: bool,
    _reader: ^strings.Reader,
}

Parser :: struct {
    source: Source,
    allocator: mem.Allocator,

    tok: tokenizer.Tokenizer,
    has_ahead: bool,
    ahead: Token,

    next_rule_id: u16,
}

file_source_init :: proc(path: string, allocator: mem.Allocator) -> Source {
    source_bytes, err := os.read_entire_file(path, allocator)
    if err != nil {
        fmt.eprintln("could not read file:", path, err)
        return Source{name = path, failed = true}
    }
    source_text := string(source_bytes)
    reader := new(strings.Reader, allocator)
    strings.reader_init(reader, source_text)

    return Source{
        name = path,
        lines = strings.split(source_text, "\n"),
        stream = strings.reader_to_stream(reader),
        _reader = reader,
    }
}

init :: proc(source: Source, allocator: mem.Allocator) -> Parser {
    return Parser {
        source = source,
        allocator = allocator,
        tok = tokenizer.init(source.stream, allocator),
        has_ahead = false,
    }
}

parse :: proc(parser: ^Parser) -> Program {
    program := Program{
        allocator = parser.allocator,
        relations = make(map[string]Relation, parser.allocator),
        rules = make([dynamic]Rule, 0, 4, parser.allocator),
        next_id = 1,
    }
    for {
        t := next_token(parser)
        if t.kind == TK.End_Of_File {
            break
        } else if t.kind == TK.Decl {
            parse_decl(parser, &program)
        } else if t.kind == TK.Def {
            parse_rule(parser, &program)
        } else if t.kind == TK.Error {
            fmt.printf("%v%v %v<%v> %v", t.val, clr.RESET, clr.ERROR, t.kind, clr.RESET)
            break
        } else {
            fmt.printf("%v%v %v<%v> %v", t.val, clr.RESET, clr.LOCATION, t.kind, clr.RESET)
            panic("waaat")
        }
    }
    return program
}

parse_expr :: proc(parser: ^Parser) -> Expr {
    lhs := parse_operand(parser, .Any_Operand)
    return prec_climbing_parse(parser, lhs, 0, .Any_Operand)
}

///////////////////////////////////////////////////////////////

@private
peek_token :: proc(parser: ^Parser) -> Token {
    if !parser.has_ahead {
        parser.ahead = next_token(parser)
        parser.has_ahead = true
    }
    return parser.ahead
}

@private
next_token :: proc(parser: ^Parser) -> Token {
    if parser.has_ahead {
        parser.has_ahead = false
        return parser.ahead
    }
    return tokenizer.next_token(&parser.tok)
}

@private
is_non_assoc :: proc(t: Token) -> bool {
    #partial switch t.kind {
    case TK.Equal, TK.Not_Equal, TK.Less_Than, TK.Less_Than_Or_Equal, TK.Greater_Than, TK.Greater_Than_Or_Equal:
        return true
    case:
        return false
    }
}

@private
is_right_assoc :: proc(t: Token) -> bool {
    return t.kind == TK.Power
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
    case TK.Semicolon:
        return 1
    case TK.Comma:
        return 2
    case TK.Equal, TK.Not_Equal, TK.Less_Than, TK.Less_Than_Or_Equal, TK.Greater_Than, TK.Greater_Than_Or_Equal:
        return 3
    case TK.Plus, TK.Minus:
        return 4
    case TK.Multiply, TK.Divide, TK.Modulo:
        return 5
    // Unary minus is at 6
    case TK.Power:
        return 7
    case:
        return NO_PRECEDENCE
    }
}

///////////////////////////////////////////////////////////////

parse_decl :: proc(parser: ^Parser, program: ^Program) -> Relation {
    t := next_token(parser)
    assert( t.kind == .Identifier )
    assert(!(t.val in program.relations))

    rel := Relation{name = t.val, arity = 0}
    rel.fields = make([dynamic]string, 0, 0, program.allocator)
    rel.types = make([dynamic]string, 0, 0, program.allocator)

    t = next_token(parser)
    assert( t.kind == TK.Left_Paren )

    for {
        name := next_token(parser)
        if name.kind == TK.Right_Paren {
            break
        } else if name.kind == TK.Comma && rel.arity != 0 {
            continue
        } else if name.kind != TK.Identifier {
            fmt.println(t)
        }
        t = next_token(parser)
        assert( t.kind == TK.Colon )
        t = next_token(parser)
        assert( t.kind == TK.Identifier )

        append(&rel.fields, name.val)
        append(&rel.types, t.val)
        rel.arity += 1
    }
    program.relations[rel.name] = rel
    return rel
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
parse_rule :: proc(parser: ^Parser, program: ^Program) {
    parser.next_rule_id += 1
    rule := Rule{id = parser.next_rule_id}
    rule.head = make([dynamic]Expr, 0, 1, parser.allocator)
    for {
        atom := parse_operand(parser, .Atom_Only)
        assert( atom.kind == .Atom )
        append(&rule.head, atom)
        rel := Relation{name=atom.op, arity=u8(len(atom.args))}
        rel.fields = make([dynamic]string, 0, int(rel.arity), program.allocator)
        rel.types = make([dynamic]string, 0, int(rel.arity), program.allocator)
        for arg in atom.args {
            append(&rel.fields, "")
            append(&rel.types, expr_type(arg))
        }
        update_relation(program, rel)

        t := peek_token(parser)
        if t.kind != TK.Comma { break }
        next_token(parser)
    }
    assert( next_token(parser).kind == TK.Colon )
    rule.body = parse_expr(parser)

    if rule.body.kind == .Error {
        for {
            if is_top_level_token(peek_token(parser)) { return }
            next_token(parser)
        }
    }

    append(&program.rules, rule)
}

@private
Operand_Mode :: enum {
    Atom_Only, No_Atom, Any_Operand
}

@private
parse_operand :: proc(parser: ^Parser, opt: Operand_Mode) -> Expr {
    t := next_token(parser)
    #partial switch t.kind {
    case TK.Int:
        assert( opt != .Atom_Only )
        e := Expr{kind = .Int, op = t.val, a = t, b = t}
        return e
    case TK.Str:
        assert( opt != .Atom_Only )
        e := Expr{kind = .Str, op = t.val, a = t, b = t}
        return e

    case TK.Identifier:
        if peek_token(parser).kind != TK.Left_Paren {
            assert( opt != .Atom_Only )
            return Expr{kind = .Var, op = t.val, a = t, b = t}
        }
        assert( opt != .No_Atom )
        next_token(parser)
        atom := make_expr(parser.allocator, .Atom, t.val)
        t2: Token
        for {
            if peek_token(parser).kind == TK.Right_Paren {
                t2 = next_token(parser)
                break
            }
            e := parse_expr_inner(parser, ARITHMETIC_PREC, .No_Atom)
            append(&atom.args, e)
            if peek_token(parser).kind == TK.Comma { next_token(parser) }
        }
        atom.a, atom.b = t, t2
        return atom

    case TK.Left_Paren:
        assert( opt != .Atom_Only )
        e := parse_expr_inner(parser, 0, opt)
        t2 := next_token(parser)
        assert( t2.kind == TK.Right_Paren )
        e.a, e.b = t, t2
        return e

    case TK.Minus:
        assert( opt != .Atom_Only )
        // The precedence level of the unary minus
        base := parse_expr_inner(parser, UNARY_PREC + 1, opt)
        return make_expr1(parser.allocator, .Unary, "--", base)

    case TK.True:
        return Expr{kind = .Atom, op = "$true"}
    case TK.False:
        return Expr{kind = .Atom, op = "$false"}

    case:
        return parse_error(parser, Expr{kind = .Error}, t, "Unexpected symbol")
    }
}

@private
parse_expr_inner :: proc(parser: ^Parser, min_prec: int, opt: Operand_Mode) -> Expr {
    lhs := parse_operand(parser, opt)
    return prec_climbing_parse(parser, lhs, min_prec, opt)
}

@private
parse_error :: proc(parser: ^Parser, err: Expr, t: Token, msg: string, hint: string="") -> Expr {
    fmt.printf("%v%v%v(%v:%v)%v %v Parse Error %v %v\n",
        clr.FILE,
        parser.source.name,
        clr.LOCATION,
        t.range.start_row,
        t.range.start_col,
        clr.RESET,
        clr.ERROR_LABEL,
        clr.RESET,
        msg)

    start, stop := int(t.range.start_col-1), int(t.range.stop_col-1)

    row: int
    space_stop: int
    if len(err.args) > 0 {
        row = int(err.args[0].a.range.start_row) - 1
        space_stop = int(err.args[0].a.range.start_col) - 1
    } else {
        row = int(t.range.start_row) - 1
        space_stop = int(start)
    }

    line := parser.source.lines[row]
    fmt.printf("%v%v%v%v%v\n", line[0:start], clr.ERROR, line[start:stop], clr.RESET, line[stop:])

    for i in 0..< space_stop { fmt.print(' ') }
    fmt.print(clr.ERROR)
    for i in space_stop..<start { fmt.print('~') }
    for i in start..<stop { fmt.print('^') }
    fmt.print(clr.RESET)
    fmt.println()

    if hint != "" { fmt.printf("%v%v%v\n", clr.HINT, hint, clr.RESET) }

    return err
}

@private
prec_climbing_parse :: proc(parser: ^Parser, lhs_: Expr, min_prec: int, opt: Operand_Mode) -> Expr {
    lhs := lhs_
    non_assoc_found := false
    ahead := peek_token(parser)
    for {
        ahead_prec := precedence(ahead)
        if !((is_non_assoc(ahead) && ahead_prec > min_prec) || ahead_prec >= min_prec ) {
            return lhs
        }
        if non_assoc_found && is_non_assoc(ahead) {
            err := make_expr1(parser.allocator, .Error, "", lhs)
            msg := "Unsupported comparison chaining"
            hint := "Break them up!"
            return parse_error(parser, err, ahead, msg, hint)
        }
        if is_non_assoc(ahead) { non_assoc_found = true }

        op := next_token(parser)
        rhs := parse_operand(parser, opt)
        ahead = peek_token(parser)
        for {
            op_prec := precedence(op)
            ahead_prec = precedence(ahead)
            if !((is_right_assoc(ahead) && ahead_prec == op_prec) || ahead_prec > op_prec) {
                break
            }
            new_prec := op_prec + (ahead_prec > op_prec ? 1 : 0)
            rhs = prec_climbing_parse(parser, rhs, new_prec, opt)
            if rhs.kind == .Error { return rhs }
            ahead = peek_token(parser)
        }

        // Flatten And, Or
        kind := to_expr_kind(op)
        if (lhs.kind == .And || lhs.kind == .Or) && lhs.kind == kind {
            append(&lhs.args, rhs)
            lhs.b = rhs.b
        } else {
            old_lhs := lhs
            lhs = make_expr2(parser.allocator, kind, op.val, lhs, rhs)
            lhs.a, lhs.b = old_lhs.a, rhs.b
        }
    }
    return lhs
}
