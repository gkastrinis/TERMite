package tests

import "core:strings"
import "core:testing"

import tokenizer ".."

@(test)
test_invalid_utf8_recovery :: proc(t: ^testing.T) {
    for prefix in ([?]string{"\xc2", "\xe2\x82", "\xf0\x90\x80", "\xc0\xaf", "\xed\xa0\x80", "\xf4\x90\x80\x80", "\xff"}) {
        for suffix in ([?]string{"abc", ""}) {
            reader := strings.Reader{s = strings.concatenate({prefix, suffix}, context.temp_allocator)}
            tok := tokenizer.init(strings.reader_to_stream(&reader), context.temp_allocator)
            for i in 0..<len(prefix) {
                bad := tokenizer.next_token(&tok)
                testing.expect_value(t, bad.kind, .Error)
                testing.expect_value(t, bad.error_kind, .Invalid_UTF8)
                testing.expect_value(t, bad.value, "")
                testing.expect_value(t, bad.range, tokenizer.Range{{i, 1, u32(i + 1)}, {i + 1, 1, u32(i + 2)}})
            }
            if suffix != "" {
                word := tokenizer.next_token(&tok)
                testing.expect_value(t, word.kind, .Identifier)
                testing.expect_value(t, word.value, suffix)
            }
            testing.expect_value(t, tokenizer.next_token(&tok).kind, .End_Of_File)
        }
    }
}

@(test)
test_utf8_boundaries :: proc(t: ^testing.T) {
    reader := strings.Reader{s = "foo\xff123\xc2+\"α�😀\"\"bad\xc2\"//\xff def\ndecl"}
    tok := tokenizer.init(strings.reader_to_stream(&reader), context.temp_allocator)
    testing.expect_value(t, tokenizer.next_token(&tok).value, "foo")
    testing.expect_value(t, tokenizer.next_token(&tok).error_kind, .Invalid_UTF8)
    testing.expect_value(t, tokenizer.next_token(&tok).value, "123")
    testing.expect_value(t, tokenizer.next_token(&tok).error_kind, .Invalid_UTF8)
    testing.expect_value(t, tokenizer.next_token(&tok).kind, .Plus)
    literal := tokenizer.next_token(&tok)
    testing.expect_value(t, literal.value, "α�😀")
    testing.expect_value(t, literal.range, tokenizer.Range{{9, 1, 10}, {20, 1, 15}})
    for source in ([?]string{"\"bad\xc2\"", "//\xff def\n"}) {
        bad := tokenizer.next_token(&tok)
        testing.expect_value(t, bad.error_kind, .Invalid_UTF8)
        testing.expect_value(t, reader.s[bad.range.start.offset:bad.range.stop.offset], source)
        testing.expect_value(t, bad.value, "")
    }
    decl := tokenizer.next_token(&tok)
    testing.expect_value(t, decl.kind, .Decl)
    testing.expect_value(t, decl.range, tokenizer.Range{{len(reader.s)-4, 2, 1}, {len(reader.s), 2, 5}})
}

@(test)
test_long_comment :: proc(t: ^testing.T) {
    body := strings.repeat("abc", 4096, context.temp_allocator)
    input := strings.concatenate({"//", body, "\xff\ndef"}, context.temp_allocator)
    reader := strings.Reader{s = input}
    tok := tokenizer.init(strings.reader_to_stream(&reader), context.temp_allocator)
    initial_capacity := cap(tok.buffer)
    bad := tokenizer.next_token(&tok)
    testing.expect_value(t, cap(tok.buffer), initial_capacity)
    testing.expect_value(t, bad.error_kind, .Invalid_UTF8)
    testing.expect_value(t, bad.value, "")
    testing.expect_value(t, bad.range, tokenizer.Range{{0, 1, 1}, {len(input)-3, 2, 1}})
    testing.expect_value(t, tokenizer.next_token(&tok).kind, .Def)
}
