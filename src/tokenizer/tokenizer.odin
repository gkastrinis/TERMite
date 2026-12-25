package tokenizer

import "core:io"
import "core:fmt"
import "core:mem"
import "core:unicode/utf8"

import theme "../theme"

Token_Kind :: enum {
    Error, End_Of_File,
    True, False, Def, Decl,
    Left_Paren, Right_Paren,
    Comma, Semicolon, Colon,
    Equal, Not_Equal, Less_Than, Less_Than_Or_Equal, Greater_Than, Greater_Than_Or_Equal,
    Plus, Minus, Multiply, Divide, Modulo, Power,
    Identifier, Str, Int,
}

Error_Kind :: enum {
    None,
    Invalid_UTF8,
    Unexpected_Character,
    Invalid_Identifier,
    Invalid_Integer,
    Unterminated_String,
    Incomplete_Operator,
    Stream_Error,
}

Token :: struct {
    kind: Token_Kind,
    value: string,
    range: Range,
    error_kind: Error_Kind,
    stream_error: io.Error,
}

Position :: struct {
    offset: int, // Zero-based byte offset.
    row: u32, // One-based row.
    col: u32, // One-based rune column.
}

// Half-open interval [start, stop).
Range :: struct {
    start: Position,
    stop: Position,
}

Tokenizer :: struct {
    stream: io.Stream,
    allocator: mem.Allocator,

    pending: [utf8.UTF_MAX]byte,
    pending_count: int,
    lookahead: rune,
    lookahead_width: int,
    lookahead_error: io.Error,
    has_lookahead: bool,

    snap: Position,
    current: Position,
    previous_cr: bool,

    buffer: [dynamic]rune,
}

init :: proc(stream: io.Stream, allocator: mem.Allocator) -> Tokenizer {
    return Tokenizer{
        stream = stream,
        allocator = allocator,
        buffer = make([dynamic]rune, 0, 64, allocator),
        has_lookahead = false,
        lookahead_error = nil,
        current = {row = 1, col = 1},
    }
}

next_token :: proc(tok: ^Tokenizer) -> Token {
    token := scan_token(tok)
    // A failed lookahead cannot establish the end of a word or operator.
    // Report the failure once, then leave EOF cached for subsequent calls.
    if tok.has_lookahead && tok.lookahead_error != nil && tok.lookahead_error != .EOF {
        token = make_error(tok, .Stream_Error, "Stream read failed")
        token.stream_error = tok.lookahead_error
        tok.lookahead_error = .EOF
    }
    return token
}

@private
scan_token :: proc(tok: ^Tokenizer) -> Token {
    mark_token_start(tok)

    for {
        r, err := peek_rune(tok)
        if err != nil { return make_token(tok, .End_Of_File, "") }
        if r == INVALID_UTF8 {
            next_rune(tok)
            return make_error(tok, .Invalid_UTF8, "Invalid UTF-8")
        }
        if is_whitespace(r) {
            next_rune(tok)
            mark_token_start(tok)
            continue
        }
        if r == '/' {
            if token, emit := scan_slash(tok); emit { return token }
            mark_token_start(tok)
            continue
        }

        if r == '"' {
            next_rune(tok)
            return scan_string(tok)

        } else if is_digit(r) {
            return scan_number(tok)

        } else if is_id_start(r) {
            return scan_identifier_or_keyword(tok)

        } else if is_boundary(r) {
            return scan_boundary(tok)

        } else {
            next_rune(tok)
            append(&tok.buffer, r)
            return make_error(tok, .Unexpected_Character, buffer_to_string(tok))
        }
    }
    unreachable()
}

print_token :: proc(t: Token) {
    fmt.printf(
        "%v%v %v<%v>%v %v:%v-%v:%v%v",
        theme.TOKEN_KIND,
        t.kind,
        theme.TOKEN_VALUE,
        t.value,
        theme.RESET,
        theme.LOCATION,
        t.range.start.row, t.range.start.col, t.range.stop.row, t.range.stop.col,
        theme.RESET,
    )
}

///////////////////////////////////////////////////////////////

@private
buffer_to_string ::proc(tok: ^Tokenizer) -> string {
    str, _ := utf8.runes_to_string(tok.buffer[:], tok.allocator)
    clear(&tok.buffer)
    return str
}

@private
is_whitespace :: proc(r: rune) -> bool {
    return r == ' ' || r == '\t' || r == '\r' || r == '\n'
}

@private
is_boundary :: proc(r: rune) -> bool {
    switch r {
    case INVALID_UTF8, '"', '(', ')', ':', ',', ';', '=', '!', '<', '>', '+', '-', '*', '/', '%', '^', '\x00':
        return true
    case:
        return is_whitespace(r)
    }
}

@private
is_id_start :: proc(r: rune) -> bool {
    return (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || r == '_'
}

@private
is_digit :: proc(r: rune) -> bool {
    return r >= '0' && r <= '9'
}

@private
is_id_main :: proc(r: rune) -> bool {
    return is_id_start(r) || is_digit(r)
}

@private
mark_token_start :: proc(tok: ^Tokenizer) {
    tok.snap = tok.current
}

// Outside the Unicode range so a literal U+FFFD remains valid input.
@private
INVALID_UTF8 :: rune(-2)

@private
read_rune :: proc(tok: ^Tokenizer) -> (rune, int, io.Error) {
    for !utf8.full_rune(tok.pending[:tok.pending_count]) {
        b, err := io.read_byte(tok.stream)
        if err != nil {
            if err != .EOF || tok.pending_count == 0 { return 0, 0, err }
            break // Truncated encoding at EOF.
        }
        tok.pending[tok.pending_count] = b
        tok.pending_count += 1
    }

    r, width := utf8.decode_rune(tok.pending[:tok.pending_count])
    // On malformed input the decoder consumes just the first byte.
    if width < tok.pending_count {
        copy(tok.pending[:], tok.pending[width:tok.pending_count])
    }
    tok.pending_count -= width
    if r == utf8.RUNE_ERROR && width == 1 { return INVALID_UTF8, width, nil }
    return r, width, nil
}

@private
peek_rune :: proc(tok: ^Tokenizer) -> (rune, io.Error) {
    if !tok.has_lookahead {
        tok.lookahead, tok.lookahead_width, tok.lookahead_error = read_rune(tok)
        tok.has_lookahead = true
    }
    return tok.lookahead, tok.lookahead_error
}

@private
next_rune :: proc(tok: ^Tokenizer) -> (rune, io.Error) {
    r, err := peek_rune(tok)
    if err != nil { return r, err }
    tok.has_lookahead = false
    tok.current.offset += tok.lookahead_width
    if r == '\r' || r == '\n' {
        if r != '\n' || !tok.previous_cr { tok.current.row += 1 }
        tok.current.col = 1
    } else {
        tok.current.col += 1
    }
    tok.previous_cr = r == '\r'
    return r, err
}

@private
make_error :: proc(tok: ^Tokenizer, kind: Error_Kind, value: string) -> Token {
    t := make_token(tok, .Error, value)
    t.error_kind = kind
    return t
}

@private
make_token :: proc(tok: ^Tokenizer, kind: Token_Kind, value: string) -> Token {
    return Token{
        kind = kind,
        value = value,
        range = {tok.snap, tok.current}
    }
}

///////////////////////////////////////////////////////////////

@private
scan_slash :: proc(tok: ^Tokenizer) -> (Token, bool) {
    next_rune(tok)

    r, err := peek_rune(tok)
    if err != nil || r != '/' { return make_token(tok, .Divide, "/"), true }
    next_rune(tok)
    invalid := false
    for {
        r, err = next_rune(tok)
        if r == INVALID_UTF8 { invalid = true }
        if err != nil || r == '\r' || r == '\n' { break }
    }
    if invalid { return make_error(tok, .Invalid_UTF8, "Invalid UTF-8 in comment"), true }
    return {}, false
}

@private
scan_string :: proc(tok: ^Tokenizer) -> Token {
    invalid := false
    in_backslash := false
    for {
        r, err := peek_rune(tok)
        if err != nil {
            if !invalid { return make_error(tok, .Unterminated_String, buffer_to_string(tok)) }
            break
        } else if r == INVALID_UTF8 {
            invalid = true
            in_backslash = false
        } else if in_backslash {
            in_backslash = false
        } else if r == '\\' {
            in_backslash = true
        } else if r == '"' {
            next_rune(tok)
            if invalid { break }
            return make_token(tok, .Str, buffer_to_string(tok))
        }
        next_rune(tok)
        if !invalid { append(&tok.buffer, r) }
    }
    clear(&tok.buffer)
    return make_error(tok, .Invalid_UTF8, "Invalid UTF-8 in string")
}

@private
scan_number :: proc(tok: ^Tokenizer) -> Token {
    for {
        r, err := peek_rune(tok)
        if err != nil || is_boundary(r) { break }
        next_rune(tok)
        append(&tok.buffer, r)

        if !is_digit(r) {
            return make_error(tok, .Invalid_Integer, buffer_to_string(tok))
        }
    }
    str := buffer_to_string(tok)
    return make_token(tok, .Int, str)
}

@private
scan_identifier_or_keyword :: proc(tok: ^Tokenizer) -> Token {
    for {
        r, err := peek_rune(tok)
        if err != nil || is_boundary(r) { break }
        next_rune(tok)
        append(&tok.buffer, r)

        if !is_id_main(r) {
            return make_error(tok, .Invalid_Identifier, buffer_to_string(tok))
        }
    }
    str := buffer_to_string(tok)
    switch str {
    case "def"  : return make_token(tok, .Def, str)
    case "decl" : return make_token(tok, .Decl, str)
    case "true" : return make_token(tok, .True, str)
    case "false": return make_token(tok, .False, str)
    case        : return make_token(tok, .Identifier, str)
    }
}

@private
scan_boundary :: proc(tok: ^Tokenizer) -> Token {
    r, _ := next_rune(tok)
    switch r {
    case '(': return make_token(tok, .Left_Paren, "(")
    case ')': return make_token(tok, .Right_Paren, ")")
    case ',': return make_token(tok, .Comma, ",")
    case ':': return make_token(tok, .Colon, ":")
    case ';': return make_token(tok, .Semicolon, ";")
    case '+': return make_token(tok, .Plus, "+")
    case '-': return make_token(tok, .Minus, "-")
    case '*': return make_token(tok, .Multiply, "*")
    case '/': return make_token(tok, .Divide, "/")
    case '%': return make_token(tok, .Modulo, "%")
    case '^': return make_token(tok, .Power, "^")
    case '=': return make_token(tok, .Equal, "=")
    case '!':
        rr, err := peek_rune(tok)
        if err == nil && rr == '=' {
            next_rune(tok)
            return make_token(tok, .Not_Equal, "!=")
        }
        return make_error(tok, .Incomplete_Operator, "!")
    case '<':
        rr, err := peek_rune(tok)
        if err == nil && rr == '=' {
            next_rune(tok)
            return make_token(tok, .Less_Than_Or_Equal, "<=")
        }
        return make_token(tok, .Less_Than, "<")
    case '>':
        rr, err := peek_rune(tok)
        if err == nil && rr == '=' {
            next_rune(tok)
            return make_token(tok, .Greater_Than_Or_Equal, ">=")
        }
        return make_token(tok, .Greater_Than, ">")
    case:
        append(&tok.buffer, r)
    }

    return make_error(tok, .Unexpected_Character, buffer_to_string(tok))
}
