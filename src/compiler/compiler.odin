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
    {"Validate", validate},
    {"Resolve relations", resolve_relations},
    {"Normalize", normalize},
    {"Type inference", infer_types},
}

compile_source :: proc(path: string, debug := false, report_path := "") -> (c: Compiler, ok: bool) {
    source := parser.load_source(path, context.allocator) or_return

    r: report.Report
    reporting := report_path != ""
    if reporting { report.init(&r, source) }
    defer if reporting { report.destroy(&r) }

    c, ok = compile(source, debug, reporting ? &r : nil)
    if !ok {
        for diagnostic in c.diagnostics {
            parser.render_diagnostic(source, diagnostic)
        }
        if debug && len(c.diagnostics) > 0 && c.diagnostics[0].kind != .Compile {
            fmt.println("Recovered program")
            parser.print_program(c.program)
        }
        return c, false
    }
    if !debug && !reporting { parser.print_program(c.program) }
    if reporting && !report.write(&r, report_path) { return c, false }
    return c, true
}

// Compile an in-memory source. The caller renders diagnostics and owns the optional report.
compile :: proc(source: parser.Source, debug := false, r: ^report.Report = nil) -> (c: Compiler, ok: bool) {
    p := parser.init(source, context.allocator)
    start: time.Tick
    if r != nil { start = time.tick_now() }
    program := parser.parse(&p)
    c = Compiler{program = program, diagnostics = p.diagnostics, next_temp_id = 1, debug = debug}
    if len(c.diagnostics) > 0 { return c, false }
    if r != nil { report.capture(r, "Parsed", program, time.tick_since(start), 0) }

    for pass in passes {
        if r != nil { start = time.tick_now() }
        pass.run(&c)
        if len(c.diagnostics) > 0 { return c, false }
        if r != nil {
            report.capture(r, pass.name, c.program, time.tick_since(start), c.next_temp_id-1)
        }
        if debug {
            fmt.println(pass.name)
            parser.print_program(c.program)
        }
    }
    return c, true
}
