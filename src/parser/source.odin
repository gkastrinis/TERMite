package parser

import "core:fmt"
import "core:io"
import "core:mem"
import "core:os"
import "core:strings"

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

// Keep diagnostic lines aligned with tokenizer rows without changing string literals.
source_lines :: proc(text: string, allocator: mem.Allocator) -> []Source_Line {
    lines := make([dynamic]Source_Line, allocator)
    start := 0
    for i := 0; i < len(text); i += 1 {
        if text[i] != '\r' && text[i] != '\n' { continue }
        append(&lines, Source_Line{text[start:i], start})
        if text[i] == '\r' && i + 1 < len(text) && text[i + 1] == '\n' { i += 1 }
        start = i + 1
    }
    append(&lines, Source_Line{text[start:], start})
    return lines[:]
}

load_source :: proc(path: string, allocator: mem.Allocator) -> (Source, bool) {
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
