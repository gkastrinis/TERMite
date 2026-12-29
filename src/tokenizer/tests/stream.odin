package tests

import "core:io"
import "core:strings"
import "core:testing"

import tokenizer ".."

// Fail at the end of the supplied prefix instead of returning ordinary EOF.
fail_after_prefix :: proc(
    data: rawptr,
    mode: io.Stream_Mode,
    p: []byte,
    offset: i64,
    whence: io.Seek_From,
) -> (i64, io.Error) {
    source := (^io.Stream)(data)
    n, err := source.procedure(source.data, mode, p, offset, whence)
    if err == .EOF { return n, .Unexpected_EOF }
    return n, err
}

@(test)
test_stream_failure :: proc(t: ^testing.T) {
    prefixes := [?]string{"", " ", "name", "123", "!", "<", ">", "/", "// comment", `"partial`}
    for prefix in prefixes {
        reader := strings.Reader{s = prefix}
        source := strings.reader_to_stream(&reader)
        stream := io.Stream{procedure = fail_after_prefix, data = &source}
        tok := tokenizer.init(stream, context.temp_allocator)

        failure := tokenizer.next_token(&tok)
        testing.expect_value(t, failure.kind, .Error)
        testing.expect_value(t, failure.error_kind, .Stream_Error)
        testing.expect_value(t, failure.value, "")
        testing.expect_value(t, failure.range.start.offset, 1 if prefix == " " else 0)
        testing.expect_value(t, failure.stream_error, .Unexpected_EOF)
        testing.expect_value(t, failure.range.stop.offset, len(prefix))
        testing.expect_value(t, failure.range.stop.col, u32(len(prefix) + 1))

        eof := tokenizer.next_token(&tok)
        testing.expect_value(t, eof.kind, .End_Of_File)
        testing.expect_value(t, eof.stream_error, .None)
        testing.expect_value(t, tokenizer.next_token(&tok), eof)
    }
}
