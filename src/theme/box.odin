package theme

import "core:fmt"
import "core:strings"

print_error :: proc(label, body: string) {
    print_box(label, body, ERROR_LABEL, ERROR)
}

print_box :: proc(label, body, label_color: string, border: string = "") {
    lines := strings.split_lines(body)
    defer delete(lines)
    label_width := line_width(label)
    width := label_width + 2
    for line in lines { width = max(width, line_width(line)) }

    bar := strings.repeat("─", width + 2)
    defer delete(bar)
    remaining := width - label_width
    fmt.printf(
        "%s┌ %s%s%s%s%s %s┐%s\n",
        border, RESET, label_color, label, RESET, border, bar[:remaining * len("─")], RESET,
    )
    for line in lines {
        fmt.printf("%s│%s %s%*s %s│%s\n", border, RESET, line, width - line_width(line), "", border, RESET)
    }
    fmt.printf("%s└%s┘%s\n\n", border, bar, RESET)
}

@private
line_width :: proc(line: string) -> int {
    width := 0
    // Skip ANSI color sequences when measuring the printed line.
    in_color := false
    for ch in line {
        if ch == '\x1b' {
            in_color = true
        } else if in_color {
            if ch == 'm' { in_color = false }
        } else {
            width += 1
        }
    }
    return width
}
