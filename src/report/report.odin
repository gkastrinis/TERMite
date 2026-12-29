package report

import "core:encoding/entity"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import parser "../parser"

Report :: struct {
    source: string,
    page, body: strings.Builder,
    stage, rules, relations: int,
}

@private
escape :: proc(s: string) -> string {
    escaped, _ := entity.escape_html(s, context.temp_allocator)
    return escaped
}

init :: proc(r: ^Report, source: parser.Source) {
    r.source = source.name
    name := escape(source.name)
    fmt.sbprintf(&r.page, `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>TERMite · %s</title><style>%s</style></head>
<body><nav><strong>TERMite</strong><small>Compilation report</small>
<a href="#source">Source</a>`, name, #load("style.css", string))
    fmt.sbprintf(&r.body, `<main><section id="source"><h1>%s</h1><pre><code>`, name)
    for line, i in source.lines {
        if i > 0 { strings.write_byte(&r.body, '\n') }
        strings.write_string(&r.body, escape(line.text))
    }
    strings.write_string(&r.body, "</code></pre></section>")
}

destroy :: proc(r: ^Report) {
    strings.builder_destroy(&r.page)
    strings.builder_destroy(&r.body)
}

// Render now because later passes can mutate the program's relations in place.
capture :: proc(r: ^Report, name: string, program: parser.Program, elapsed: time.Duration, temps: int) {
    r.stage += 1
    b := &r.body
    fmt.sbprintf(&r.page, `<a href="#stage-%d">%s</a>`, r.stage, escape(name))
    fmt.sbprintf(b, `<section id="stage-%d"><h2>%s <small>%v</small></h2>`, r.stage, escape(name), elapsed)
    rules, relations := len(program.rules), len(program.relations)
    fmt.sbprintf(b, `<p>Rules %d`, rules)
    if r.stage > 1 { fmt.sbprintf(b, " (%+d)", rules-r.rules) }
    fmt.sbprintf(b, " · Relations %d", relations)
    if r.stage > 1 { fmt.sbprintf(b, " (%+d)", relations-r.relations) }
    fmt.sbprintf(b, " · Temporaries %d</p>", temps)
    r.rules, r.relations = rules, relations

    if relations > 0 {
        strings.write_string(b, "<h3>Relations</h3>")
        names := make([dynamic]string, 0, relations)
        defer delete(names)
        for key in program.relations { append(&names, key) }
        slice.sort(names[:])
        for key in names {
            rel := program.relations[key]
            fmt.sbprintf(b, `<pre data-relation="%s"><b>%s</b>/%d(`, escape(key), escape(key), rel.arity)
            for typ, i in rel.types {
                if i > 0 { strings.write_string(b, ", ") }
                if rel.fields[i] != "" { fmt.sbprintf(b, "%s: ", escape(rel.fields[i])) }
                fmt.sbprintf(b, "<em>%s</em>", escape(typ))
            }
            strings.write_string(b, ")</pre>")
        }
    }
    strings.write_string(b, "<h3>Rules</h3>")
    for rule in program.rules {
        origin := rule.original_id != 0 ? rule.original_id : rule.id
        fmt.sbprintf(b, `<article data-origin="%d" id="stage-%d-rule-%d"><small>#%d`, origin, r.stage, rule.id, rule.id)
        if rule.original_id != 0 {
            fmt.sbprintf(b, ` · <a href="#stage-1-rule-%d">Original #%d</a>`, rule.original_id, rule.original_id)
        }
        strings.write_string(b, "</small><pre>")
        if !(rule.body.kind == .Atom && rule.body.op == "$true") {
            render_expr(b, rule.body)
            strings.write_byte(b, '\n')
        }
        for atom, i in rule.head {
            if i > 0 { strings.write_byte(b, '\n') }
            strings.write_string(b, "<strong>→</strong> ")
            render_expr(b, atom)
        }
        strings.write_string(b, "</pre></article>")
    }
    strings.write_string(b, "</section>")
}

@private
render_expr :: proc(b: ^strings.Builder, e: parser.Expr, indent := 0) {
    op := escape(e.op)
    switch e.kind {
    case .Error: strings.write_string(b, "&lt;error&gt;")
    case .Int: fmt.sbprintf(b, "<em>%s</em>", op)
    case .Str: fmt.sbprintf(b, `<em>"%s"</em>`, op)
    case .Var:
        if strings.has_prefix(e.op, "$") {
            fmt.sbprintf(b, "<strong>%s</strong>", op)
        } else {
            fmt.sbprintf(b, "<var>%s</var>", op)
        }
    case .Unary:
        strings.write_byte(b, '-')
        render_expr(b, e.args[0])
    case .And:
        for arg, i in e.args {
            if i > 0 { strings.write_byte(b, '\n') }
            render_expr(b, arg, indent)
        }
    case .Or:
        write_indent(b, indent)
        strings.write_string(b, "<strong>Union</strong>\n")
        for arg, i in e.args {
            if i > 0 {
                strings.write_byte(b, '\n')
                write_indent(b, indent + 1)
                strings.write_string(b, "<strong>---------</strong>\n")
            }
            render_expr(b, arg, indent + 1)
        }
    case .Atom, .Binary:
        write_indent(b, indent)
        if e.kind == .Atom { fmt.sbprintf(b, "<b>%s</b>", op) }
        strings.write_byte(b, '(')
        for arg, i in e.args {
            if i > 0 {
                if e.kind == .Atom {
                    strings.write_string(b, ", ")
                } else {
                    fmt.sbprintf(b, " %s ", op)
                }
            }
            render_expr(b, arg)
        }
        strings.write_byte(b, ')')
    }
}

@private
write_indent :: proc(b: ^strings.Builder, indent: int) {
    for _ in 0..<indent { strings.write_string(b, "    ") }
}

write :: proc(r: ^Report, path: string) -> bool {
    source, err := os.stat(r.source, context.temp_allocator)
    dest, dest_err := os.stat(path, context.temp_allocator)
    if err != nil || (dest_err == nil && os.same_file(source, dest)) {
        fmt.eprintln("Cannot safely write report for", r.source, "to", path)
        return false
    }
    strings.write_string(&r.page, "</nav>")
    strings.write_string(&r.page, strings.to_string(r.body))
    fmt.sbprintf(&r.page, `</main>
<div id="viewer" hidden>
<header><div class="toolbar"><strong>TERMite</strong><span>%s</span>
<button id="swap">⇄ Swap</button><button id="mode">Single view</button></div>
<div class="columns">
<div><select aria-label="Left stage"></select><p></p></div>
<div><select aria-label="Right stage"></select><p></p></div>
</div></header>
<main></main></div>
<script>%s</script></body></html>`, escape(r.source), #load("compare.js", string))
    if failure := os.write_entire_file(path, strings.to_string(r.page)); failure != nil {
        fmt.eprintln("Could not write report:", path, failure)
        return false
    }
    return true
}
