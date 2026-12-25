package tests

import "core:math/rand"
import "core:strings"
import tokenizer ".."

Case :: struct {
    source: strings.Builder,
    expected: [dynamic]tokenizer.Token,
    row: u32,
    col: u32,
    pending_separator: bool,
    previous_cr: bool,
}

write_source :: proc(c: ^Case, s: string) {
    strings.write_string(&c.source, s)
    for r in s {
        if r == '\r' || r == '\n' {
            if !(c.previous_cr && r == '\n') { c.row += 1 }
            c.col = 1
        } else {
            c.col += 1
        }
        c.previous_cr = r == '\r'
    }
}

emit :: proc(c: ^Case, kind: tokenizer.Token_Kind, source: string) {
    emit_value(c, kind, source, source)
}

emit_value :: proc(c: ^Case, kind: tokenizer.Token_Kind, source, value: string, error_kind: tokenizer.Error_Kind = .None) {
    // Decide spacing only at the start of a generator, keeping sequences intact.
    if c.pending_separator {
        c.pending_separator = false
        n := len(c.expected)
        if rand.int_max(2) == 0 || (n > 0 && needs_separator(c.expected[n-1].kind, kind)) {
            gen_separator(c)
        }
    }
    start := tokenizer.Position{len(strings.to_string(c.source)), c.row, c.col}
    write_source(c, source)
    append(&c.expected, tokenizer.Token{
        kind = kind, value = value, error_kind = error_kind,
        range = {start, {start.offset + len(source), c.row, c.col}},
    })
}

gen_length :: proc() -> int {
    edges := [?]int{0, 1, 2, 3, 63, 64, 65, 127, 128, 129, 1024}
    if rand.int_max(4) == 0 { return edges[rand.int_max(len(edges))] }
    return rand.int_max(16)
}

pick :: proc(items: []string) -> string {
    return items[rand.int_max(len(items))]
}

letters :: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_"
digits :: "0123456789"

word :: proc(number: bool) -> string {
    first := digits if number else letters
    rest := digits if number else letters + digits
    b := strings.builder_make(context.allocator)
    strings.write_byte(&b, first[rand.int_max(len(first))])
    for _ in 1..<max(1, gen_length()) {
        strings.write_byte(&b, rest[rand.int_max(len(rest))])
    }
    return strings.to_string(b)
}

Lexeme :: struct {
    kind: tokenizer.Token_Kind,
    text: string,
}

keywords := [?]Lexeme{{.Def,"def"}, {.Decl,"decl"}, {.True,"true"}, {.False,"false"}}

gen_keyword :: proc(c: ^Case) {
    k := keywords[rand.int_max(len(keywords))]
    emit(c, k.kind, k.text)
}

gen_identifier :: proc(c: ^Case) {
    s := word(false)
    for k in keywords {
        if s == k.text { s = strings.concatenate({s, "_"}); break }
    }
    emit(c, .Identifier, s)
}

gen_almost_keyword :: proc(c: ^Case) {
    s := keywords[rand.int_max(len(keywords))].text
    switch rand.int_max(3) {
    case 0: s = s[:len(s)-1]
    case 1: s = strings.concatenate({"_", s})
    case 2: s = strings.concatenate({s, pick({"1", "_", "X"})})
    }
    emit(c, .Identifier, s)
}

gen_integer :: proc(c: ^Case) {
    emit(c, .Int, word(true))
}

string_body :: proc() -> string {
    b := strings.builder_make(context.allocator)
    for _ in 0..<gen_length() {
        strings.write_string(&b, pick({"a", "7", " ", "λ", "🐜", "//", "\t", "\r", "\n",
                                       "\\\"", "\\\\", "\\q", "\\\n", "!"}))
    }
    return strings.to_string(b)
}

gen_string :: proc(c: ^Case) {
    body := string_body()
    emit_value(c, .Str, strings.concatenate({"\"", body, "\""}), body)
}

gen_symbol :: proc(c: ^Case) {
    symbols := [?]Lexeme{
        {.Left_Paren,"("}, {.Right_Paren,")"}, {.Comma,","}, {.Colon,":"}, {.Semicolon,";"},
        {.Plus,"+"}, {.Minus,"-"}, {.Multiply,"*"}, {.Divide,"/"}, {.Modulo,"%"}, {.Power,"^"},
        {.Equal,"="}, {.Not_Equal,"!="}, {.Less_Than,"<"}, {.Less_Than_Or_Equal,"<="},
        {.Greater_Than,">"}, {.Greater_Than_Or_Equal,">="},
    }
    s := symbols[rand.int_max(len(symbols))]
    emit(c, s.kind, s.text)
}

// Adjacent tokens whose boundaries are known without scanning the source.
gen_sequence :: proc(c: ^Case) {
    switch rand.int_max(6) {
    case 0: emit(c, .Less_Than_Or_Equal, "<="); emit(c, .Equal, "=")
    case 1: emit(c, .Less_Than, "<"); emit(c, .Less_Than_Or_Equal, "<=")
    case 2: gen_string(c); gen_string(c)
    case 3: gen_identifier(c); emit(c, .Divide, "/"); gen_integer(c)
    case 4: emit(c, .Minus, "-"); gen_integer(c)
    case 5: emit(c, .Left_Paren, "("); gen_keyword(c); emit(c, .Right_Paren, ")")
    }
}

needs_separator :: proc(left, right: tokenizer.Token_Kind) -> bool {
    words :: bit_set[tokenizer.Token_Kind]{.Identifier, .Int, .True, .False, .Def, .Decl}
    // Error fragments can also start with a word.
    if left in words { return right in words || right == .Error }
    if left == .Divide { return right == .Divide }
    return (left == .Less_Than || left == .Greater_Than) && right == .Equal
}

ends_in_divide :: proc(c: ^Case) -> bool {
    n := len(c.expected)
    return n > 0 && c.expected[n-1].kind == .Divide
}

gen_separator :: proc(c: ^Case) {
    comment := rand.int_max(4) == 0
    if !comment || ends_in_divide(c) {
        write_source(c, pick({" ", "   ", "\t", "\n", "\r", "\r\n", " \t\n"}))
    }
    if comment {
        write_source(c, gen_comment(gen_length(), pick({"\r", "\n", "\r\n"}), context.allocator))
    }
}

emit_error :: proc(c: ^Case, kind: tokenizer.Error_Kind, source: string) {
    emit_value(c, .Error, source, source, kind)
}

gen_error :: proc(c: ^Case) {
    switch rand.int_max(4) {
    case 0: emit_error(c, .Unexpected_Character, pick({"@", "$", "λ", "🐜", "."}))
    case 1: emit_error(c, .Invalid_Identifier, strings.concatenate({word(false), pick({"@", "$", "λ", "."})}))
    case 2: emit_error(c, .Invalid_Integer, strings.concatenate({word(true), pick({"a", "_", ".", "x"})}))
    case 3: emit_error(c, .Incomplete_Operator, "!")
    }
}

gen_unterminated_string :: proc(c: ^Case) {
    body := strings.concatenate({string_body(), pick({"", "\\"})})
    emit_value(c, .Error, strings.concatenate({"\"", body}), body, .Unterminated_String)
}
