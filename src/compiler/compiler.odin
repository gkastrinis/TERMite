package compiler

import "core:fmt"
import "core:time"
import report "../report"

import parser "../parser"

@private
Expr :: parser.Expr
@private
Program :: parser.Program
@private
Rule :: parser.Rule
@private
Relation :: parser.Relation

Compiler :: struct {
    program: Program,
    diagnostics: [dynamic]parser.Diagnostic,
    original_rules: [dynamic]Rule,
    next_temp_id: int,
    debug: bool,
}

@private
Pass :: struct {
    name: string,
    run: proc(c: ^Compiler),
}

@private
passes := [?]Pass{
    {"Normalize", normalize},
    {"Type inference", infer_types},
}

compile_source :: proc(path: string, debug := false, report_path := "") -> (c: Compiler, ok: bool) {
    source := parser.load_source(path, context.allocator) or_return

    p := parser.init(source, context.allocator)
    reporting := report_path != ""
    r: report.Report
    start: time.Tick
    if reporting {
        report.init(&r, source)
        start = time.tick_now()
    }
    defer if reporting { report.destroy(&r) }
    program := parser.parse(&p)
    if reporting && len(p.diagnostics) == 0 {
        report.capture(&r, "Parsed", program, time.tick_since(start), 0)
    }
    c = Compiler{program = program, next_temp_id = 1, debug = debug}
    if len(p.diagnostics) > 0 {
        for diagnostic in p.diagnostics {
            parser.render_diagnostic(source, diagnostic)
        }
        if debug {
            fmt.println("Recovered program")
            parser.print_program(program)
        }
        return c, false
    }
    if c.debug {
        fmt.println("Original program")
        parser.print_program(c.program)
    }
    for pass in passes {
        if reporting { start = time.tick_now() }
        pass.run(&c)
        if len(c.diagnostics) > 0 {
            for diagnostic in c.diagnostics {
                parser.render_diagnostic(source, diagnostic)
            }
            return c, false
        }
        if reporting {
            report.capture(&r, pass.name, c.program, time.tick_since(start), c.next_temp_id-1)
        }
        if c.debug {
            fmt.println(pass.name)
            parser.print_program(c.program)
        }
    }
    if !c.debug && !reporting {
        parser.print_program(c.program)
    }
    if reporting && !report.write(&r, report_path) { return c, false }
    return c, true
}
