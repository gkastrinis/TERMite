package tests

import "core:math/rand"
import "core:strings"

import tokenizer ".."

Case :: struct {
    source: strings.Builder,
    expected: [dynamic]tokenizer.Token,
    row: u32,
    col: u32,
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

emit_value :: proc(
    c: ^Case,
    kind: tokenizer.Token_Kind,
    source, value: string,
    error_kind: tokenizer.Error_Kind = .None,
) {
    if kind != .End_Of_File {
        n := len(c.expected)
        if rand.int_max(2) == 0 || (n > 0 && needs_separator(c.expected[n - 1], kind)) {
            gen_separator(c)
        }
    }
    append_expected(c, kind, source, value, error_kind)
}

// Keep fragments of a single generated sequence adjacent.
append_expected :: proc(
    c: ^Case,
    kind: tokenizer.Token_Kind,
    source, value: string,
    error_kind: tokenizer.Error_Kind = .None,
) {
    start := tokenizer.Position{len(strings.to_string(c.source)), c.row, c.col}
    write_source(c, source)
    append(&c.expected, tokenizer.Token{
        kind = kind,
        value = value,
        error_kind = error_kind,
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

needs_separator :: proc(previous: tokenizer.Token, right: tokenizer.Token_Kind) -> bool {
    left := previous.kind
    if previous.error_kind == .Incomplete_Operator { return right == .Equal }
    words :: bit_set[tokenizer.Token_Kind]{.Identifier, .Int, .True, .False, .Def, .Decl}
    // Error fragments can also start with a word.
    if left in words { return right in words || right == .Error }
    if left == .Divide { return right == .Divide }
    return (left == .Less_Than || left == .Greater_Than) && right == .Equal
}

gen_separator :: proc(c: ^Case, at_eof := false) {
    comment := rand.int_max(4) == 0
    n := len(c.expected)
    if !comment || (n > 0 && c.expected[n - 1].kind == .Divide) {
        write_source(c, pick({" ", "   ", "\t", "\n", "\r", "\r\n", " \t\n"}))
    }
    if comment {
        ending := "" if at_eof else pick({"\r", "\n", "\r\n"})
        write_source(c, gen_comment(gen_length(), ending, context.allocator))
    }
}

emit_error :: proc(c: ^Case, kind: tokenizer.Error_Kind, source: string) {
    emit_value(c, .Error, source, "", kind)
}

gen_invalid_utf8 :: proc(c: ^Case, at_eof := false) {
    // Stray continuation, invalid lead, truncated, overlong, surrogate, out of range.
    bad := pick({"\x80", "\xff", "\xc2", "\xe2\x82", "\xf0\x90\x80", "\xc0\xaf",
                 "\xe0\x80\x80", "\xed\xa0\x80", "\xf4\x90\x80\x80"})
    switch rand.int_max(3) {
    case 0:
        for i in 0..<len(bad) {
            append_expected(c, .Error, bad[i:i + 1], "", .Invalid_UTF8)
        }
        if !at_eof { append_expected(c, .Def, "def", "def") }
    case 1:
        tail := "" if at_eof else strings.concatenate({string_body(), "\""})
        emit_error(c, .Invalid_UTF8, strings.concatenate({"\"", string_body(), bad, tail}))
    case 2:
        n := len(c.expected)
        if n > 0 && c.expected[n - 1].kind == .Divide { write_source(c, " ") }
        prefix := gen_comment(gen_length(), "", context.allocator)
        ending := "" if at_eof else pick({"\n", "\r", "\r\n"})
        // The comment consumes the first newline rune. LF after CR is whitespace.
        source := strings.concatenate({prefix, bad, ending[:min(1, len(ending))]})
        append_expected(c, .Error, source, "", .Invalid_UTF8)
        if ending == "\r\n" { write_source(c, "\n") }
    }
}

gen_error :: proc(c: ^Case) {
    switch rand.int_max(5) {
    case 0: emit_error(c, .Unexpected_Character, pick({"@", "$", "λ", "🐜", "."}))
    case 1: emit_error(c, .Invalid_Identifier, strings.concatenate({word(false), pick({"@", "$", "λ", "."})}))
    case 2: emit_error(c, .Invalid_Integer, strings.concatenate({word(true), pick({"a", "_", ".", "x"})}))
    case 3: emit_error(c, .Incomplete_Operator, "!")
    case 4: gen_invalid_utf8(c)
    }
}

gen_unterminated_string :: proc(c: ^Case) {
    body := strings.concatenate({string_body(), pick({"", "\\"})})
    emit_error(c, .Unterminated_String, strings.concatenate({"\"", body}))
}
