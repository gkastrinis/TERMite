package termite

import "core:fmt"
import "core:os"

import compiler "./compiler"

main :: proc() {
    args := os.args
    if len(args) < 2 || len(args) > 4 || args[1] == "--report" ||
       (len(args) >= 3 && args[2] != "--report") || (len(args) == 4 && args[3] == "") {
        fmt.eprintf("usage: %v <file> [--report [output.html]]\n", args[0])
        os.exit(1)
    }
    path := args[1]
    report_path := ""
    if len(args) == 4 {
        report_path = args[3]
    } else if len(args) == 3 {
        ext := os.ext(path)
        if ext == os.base(path) { ext = "" }
        report_path = fmt.tprintf("%s.report.html", path[:len(path)-len(ext)])
    }
    _, ok := compiler.compile_source(path, debug = report_path == "", report_path = report_path)
    if !ok {
        os.exit(1)
    }
    if report_path != "" { fmt.println(report_path) }
}
