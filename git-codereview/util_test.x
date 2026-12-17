// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import encoding.json
import fmt
import net
import net.http
import os
import os.exec
import path.filepath
import reflect
import regexp
import runtime.debug
import strings
import sync
import testing

let mutable gitversion = "unknown git version"

struct GitTest {
    pwd: string,
    tmpdir: string,
    server: string,
    client: string,
    nwork: integer,
    nwork_server: integer,
    nwork_other: integer,
}

// resetReadOnlyFlagAll resets windows read-only flag
// set on path and any children it contains.
// The flag is set by git and has to be removed.
// os.Remove refuses to remove files with read-only flag set.
function reset_read_only_flag_all(mutable path: string) -> Error {
    let (mutable fi, mutable err) = os::stat(path)
    if err != nil {
        return err
    }
    if not fi.is_dir() {
        return os::chmod(path, 0666)
    }
    let (mutable fd, _tmp) = os::open(path)
    err = _tmp
    if err != nil {
        return err
    }
    defer fd.close()
    let (mutable names, _) = fd.readdirnames(-1)
    for name in names {
        reset_read_only_flag_all((path + (filepath::SEPARATOR as string)) + name)
    }
    return nil
}

function (mutable gt: &GitTest).done() {
    os::chdir(gt.pwd)
    reset_read_only_flag_all(gt.tmpdir)
    os::remove_all(gt.tmpdir)
    cached_config = nil
}

// doWork simulates commit 'n' touching 'file' in 'dir'
function do_work(mutable t: &testing::T, mutable n: integer, mutable dir: string, mutable file: string, mutable changeid: string, mutable msg: string) {
    t.helper()
    write(t, (dir + "/") + file, fmt::sprintf("new content %d", n), 0644)
    trun(t, dir, "git", "add", file)
    let mutable suffix_1 = ""
    if n > 1 {
        suffix_1 = fmt::sprintf(" #%d", n)
    }
    if msg != "" {
        msg += "\n\n"
    }
    let mutable cmsg = fmt::sprintf("%smsg%s\n\nChange-Id: I%d%s\n", msg, suffix_1, n, changeid)
    trun(t, dir, "git", "commit", "-m", cmsg)
}

function (mutable gt: &GitTest).work(mutable t: &testing::T) {
    t.helper()
    if gt.nwork == 0 {
        trun(t, gt.client, "git", "checkout", "-b", "work")
        trun(t, gt.client, "git", "branch", "--set-upstream-to", "origin/main")
        trun(t, gt.client, "git", "tag", "work")
    }
    gt.nwork += 1
    do_work(t, gt.nwork, gt.client, "file", "23456789", "")
}

function (mutable gt: &GitTest).work_file(mutable t: &testing::T, mutable file: string) {
    t.helper()
    gt.nwork += 1
    do_work(t, gt.nwork, gt.client, file, "23456789", "")
}

function (mutable gt: &GitTest).server_work(mutable t: &testing::T) {
    t.helper()
    gt.nwork_server += 1
    do_work(t, gt.nwork_server, gt.server, "file", "23456789", "")
}

function (mutable gt: &GitTest).server_work_unrelated(mutable t: &testing::T, mutable msg: string) {
    t.helper()
    gt.nwork_other += 1
    do_work(t, gt.nwork_other, gt.server, "otherfile", "9999", msg)
}

function new_git_test(mutable t: &testing::T) -> &GitTest {
    let mutable gt: &GitTest = nil
    t.helper()
    let (_, mutable err) = exec::look_path("git")
    if err != nil {
        t.skipf("cannot find git in path: %v", err)
    }
    let (mutable tmpdir, _tmp) = os::mkdir_temp("", "git-codereview-test")
    err = _tmp
    if err != nil {
        t.fatal(err)
    }
    defer function() {
        if gt == nil {
            os::remove_all(tmpdir)
        }
    }()
    gitversion = trun(t, tmpdir, "git", "--version")
    let mutable server = tmpdir + "/git-origin"
    mkdir(t, server)
    write(t, server + "/file", "this is main", 0644)
    write(t, server + "/.gitattributes", "* -text\n", 0644)
    trun(t, server, "git", "init", ".")
    trun(t, server, "git", "config", "user.name", "gopher")
    trun(t, server, "git", "config", "user.email", "gopher@example.com")
    trun(t, server, "git", "add", "file", ".gitattributes")
    trun(t, server, "git", "commit", "-m", "initial commit")
    trun(t, server, "git", "branch", "-M", "certainly-not-main")
    trun(t, server, "git", "branch", "-M", "main")
    for name in ([string]) { "dev.branch", "release.branch" } {
        trun(t, server, "git", "checkout", "main")
        trun(t, server, "git", "checkout", "-b", name)
        write(t, (server + "/file.") + name, "this is " + name, 0644)
        let mutable cfg = ("branch: " + name) + "\n"
        if name == "dev.branch" {
            cfg += "parent-branch: main\n"
        }
        write(t, server + "/codereview.cfg", cfg, 0644)
        trun(t, server, "git", "add", "file." + name, "codereview.cfg")
        trun(t, server, "git", "commit", "-m", "on " + name)
    }
    trun(t, server, "git", "checkout", "main")
    let mutable client = tmpdir + "/git-client"
    mkdir(t, client)
    trun(t, client, "git", "clone", server, ".")
    trun(t, client, "git", "config", "user.name", "gopher")
    trun(t, client, "git", "config", "user.email", "gopher@example.com")
    {
        let (_, mutable err_1) = os::stat(client + "/.git/hooks")
        if os::is_not_exist(err_1) {
            mkdir(t, client + "/.git/hooks")
        }
    }
    for h in hook_files {
        write(t, (client + "/.git/hooks/") + h, "#!/bin/sh\nexit 0\n", 0755)
    }
    trun(t, client, "git", "config", "core.editor", "false")
    let (mutable pwd, _tmp_1) = os::getwd()
    err = _tmp_1
    if err != nil {
        t.fatal(err)
    }
    {
        let mutable err_2 = os::chdir(client)
        if err_2 != nil {
            t.fatal(err_2)
        }
    }
    gt = &GitTest { pwd: pwd, tmpdir: tmpdir, server: server, client: client }
    return gt
}

function (mutable gt: &GitTest).enable_gerrit(mutable t: &testing::T) {
    t.helper()
    write(t, gt.server + "/codereview.cfg", "gerrit: myserver\n", 0644)
    trun(t, gt.server, "git", "add", "codereview.cfg")
    trun(t, gt.server, "git", "commit", "-m", "add gerrit")
    trun(t, gt.client, "git", "pull", "-r")
}

function (mutable gt: &GitTest).remove_stub_hooks() {
    os::remove_all(gt.client + "/.git/hooks/")
}

function mkdir(mutable t: &testing::T, mutable dir: string) {
    {
        let mutable err = os::mkdir(dir, 0777)
        if err != nil {
            t.helper()
            t.fatal(err)
        }
    }
}

function chdir(mutable t: &testing::T, mutable dir: string) {
    {
        let mutable err = os::chdir(dir)
        if err != nil {
            t.helper()
            t.fatal(err)
        }
    }
}

function write(mutable t: &testing::T, mutable file: string, mutable data: string, mutable perm: os::FileMode) {
    {
        let mutable err = os::write_file(file, (data as [byte]), perm)
        if err != nil {
            t.helper()
            t.fatal(err)
        }
    }
}

function read(mutable t: &testing::T, mutable file: string) -> [byte] {
    let (mutable b, mutable err) = os::read_file(file)
    if err != nil {
        t.helper()
        t.fatal(err)
    }
    return b
}

function remove(mutable t: &testing::T, mutable file: string) {
    {
        let mutable err = os::remove_all(file)
        if err != nil {
            t.helper()
            t.fatal(err)
        }
    }
}

function trun(mutable t: &testing::T, mutable dir: string, mutable cmdline: [string]...) -> string {
    let mutable cmd = exec::command(cmdline[0], cmdline[1..]...)
    cmd.dir = dir
    set_english_locale(cmd)
    cmd.env = cmd.env.appending("GIT_CONFIG_GLOBAL=" + os::DEV_NULL).appending("GIT_CONFIG_SYSTEM=" + os::DEV_NULL)
    let (mutable out, mutable err) = cmd.combined_output()
    if err != nil {
        t.helper()
        if cmdline[0] == "git" {
            t.fatalf("in %s/, ran %s with %s:\n%v\n%s", filepath::base(dir), cmdline, gitversion, err, out)
        }
        t.fatalf("in %s/, ran %s: %v\n%s", filepath::base(dir), cmdline, err, out)
    }
    return (out as string)
}

// fromSlash is like filepath.FromSlash, but it ignores ! at the start of the path
// and " (staged)" at the end.
function from_slash(mutable path: string) -> string {
    if (path.length() > 0) and (path[0] == '!') {
        return "!" + from_slash(path[1..])
    }
    if strings::has_suffix(path, " (staged)") {
        return from_slash(path[..<path.length() - " (staged)".length()]) + " (staged)"
    }
    return filepath::from_slash(path)
}

let mutable run_log: [string]
let mutable test_stderr: &bytes::Buffer
let mutable test_stdout: &bytes::Buffer
let mutable died: boolean
let mutable main_can_die: boolean

function test_main_died(mutable t: &testing::T, mutable args: [string]...) {
    t.helper()
    main_can_die = true
    test_main(t, args...)
    if not died {
        t.fatalf("expected to die, did not\nstdout:\n%sstderr:\n%s", test_stdout, test_stderr)
    }
}

function test_main(mutable t: &testing::T, mutable args: [string]...) {
    t.helper()
    *no_run = false
    *verbose = 0
    cached_config = nil
    t.logf("git-codereview %s", strings::join(args, " "))
    let mutable can_die = main_can_die
    main_can_die = false
    defer function() {
        t.helper()
        run_log = run_log_trap
        test_stdout = stdout_trap
        test_stderr = stderr_trap
        exit_trap = nil
        run_log_trap = nil
        stdout_trap = nil
        stderr_trap = nil
        {
            let mutable err = recover()
            if err != nil {
                if died and can_die {
                    return
                }
                let mutable msg: string = ""
                if died {
                    msg = "died"
                } else {
                    msg = fmt::sprintf("panic: %v\n%s", err, debug::stack())
                }
                t.fatalf("%s\nstdout:\n%sstderr:\n%s", msg, test_stdout, test_stderr)
            }
        }
        if test_stdout.len() > 0 {
            t.logf("stdout:\n%s", test_stdout)
        }
        if test_stderr.len() > 0 {
            t.logf("stderr:\n%s", test_stderr)
        }
    }()
    exit_trap = function() {
        died = true
        panic("died")
    }
    died = false
    run_log_trap = ([string])::with_length(0)
    stdout_trap = &bytes::Buffer {}
    stderr_trap = &bytes::Buffer {}
    os::args = ([string]) { "git-codereview" }.extend(args)
    main()
}

function test_ran(mutable t: &testing::T, mutable cmds: [string]...) {
    if cmds == nil {
        cmds = ([string])::with_length(0)
    }
    if not reflect::deep_equal(run_log, cmds) {
        t.helper()
        t.errorf("ran:\n%s", strings::join(run_log, "\n"))
        t.errorf("wanted:\n%s", strings::join(cmds, "\n"))
    }
}

function test_printed(mutable t: &testing::T, mutable buf: &bytes::Buffer, mutable name: string, mutable messages: [string]...) {
    let mutable all = buf.string()
    let mutable errors: bytes::Buffer = bytes::Buffer {}
    for msg in messages {
        if strings::has_prefix(msg, "!") {
            if strings::contains(all, msg[1..]) {
                fmt::fprintf(&errors, "%s does (but should not) contain %q\n", name, msg[1..])
            }
            continue
        }
        if not strings::contains(all, msg) {
            fmt::fprintf(&errors, "%s does not contain %q\n", name, msg)
        }
    }
    if errors.len() > 0 {
        t.helper()
        t.fatalf("wrong output\n%s%s:\n%s", &errors, name, all)
    }
}

function test_hide_rev_hashes(mutable t: &testing::T) {
    for b in ([&bytes::Buffer]) { test_stdout, test_stderr } {
        let mutable out = b.bytes()
        out = regexp::must_compile("\\b[0-9a-f]{7}\\b").replace_all_literal(out, ("REVHASH" as [byte]))
        out = regexp::must_compile("\\b\\d{4}-\\d{2}-\\d{2}\\b").replace_all_literal(out, ("DATE" as [byte]))
        b.reset()
        b.write(out)
    }
}

function test_printed_stdout(mutable t: &testing::T, mutable messages: [string]...) {
    t.helper()
    test_printed(t, test_stdout, "stdout", messages...)
}

function test_printed_stderr(mutable t: &testing::T, mutable messages: [string]...) {
    t.helper()
    test_printed(t, test_stderr, "stderr", messages...)
}

function test_no_stdout(mutable t: &testing::T) {
    if test_stdout.len() != 0 {
        t.helper()
        t.fatalf("unexpected stdout:\n%s", test_stdout)
    }
}

function test_no_stderr(mutable t: &testing::T) {
    if test_stderr.len() != 0 {
        t.helper()
        t.fatalf("unexpected stderr:\n%s", test_stderr)
    }
}

struct GerritServer {
    l: net::Listener,
    mu: sync::Mutex,
    reply: {string: GerritReply},
}

function new_gerrit_server(mutable t: &testing::T) -> &GerritServer {
    let (mutable l, mutable err) = net::listen("tcp", "127.0.0.1:0")
    if err != nil {
        t.helper()
        t.fatalf("starting fake gerrit: %v", err)
    }
    auth.initialized = true
    auth.host = l.addr().string()
    auth.url = "http://" + auth.host
    auth.project = "proj"
    auth.user = "gopher"
    auth.password = "PASSWORD"
    let mutable s = &GerritServer { l: l, reply: ({string: GerritReply})::new() }
    concurrently { http::serve(l, s) }
    return s
}

function (mutable s: &GerritServer).done() {
    s.l.close()
    auth.initialized = false
    auth.host = ""
    auth.url = ""
    auth.project = ""
    auth.user = ""
    auth.password = ""
}

struct GerritReply {
    status: integer,
    body: string,
    json: any,
    f: () -> GerritReply,
}

function (mutable s: &GerritServer).set_reply(mutable path: string, mutable reply: GerritReply) {
    s.mu.lock()
    defer s.mu.unlock()
    s.reply[path] = reply
}

function (mutable s: &GerritServer).set_json(mutable id: string, mutable json_1: string) {
    s.set_reply("/a/changes/proj~main~" + id, GerritReply { body: ")]}'\n" + json_1 })
}

export function (mutable s: &GerritServer).serve_http(mutable w: http::ResponseWriter, mutable req: &http::Request) {
    if req.url.path == "/a/changes/" {
        s.serve_changes_query(w, req)
        return
    }
    s.mu.lock()
    defer s.mu.unlock()
    let (mutable reply, mutable ok) = s.reply[req.url.path]
    if not ok {
        http::not_found(w, req)
        return
    }
    if reply.f != nil {
        reply = reply.f()
    }
    if reply.status != 0 {
        w.write_header(reply.status)
    }
    if reply.json != nil {
        let (mutable body, mutable err) = json::marshal(reply.json)
        if err != nil {
            dief("%v", err)
        }
        reply.body = ")]}'\n" + (body as string)
    }
    if reply.body.length() > 0 {
        w.write((reply.body as [byte]))
    }
}

function (mutable s: &GerritServer).serve_changes_query(mutable w: http::ResponseWriter, mutable req: &http::Request) {
    s.mu.lock()
    defer s.mu.unlock()
    let mutable qs = req.url.query()["q"]
    if qs.length() > 10 {
        http::error_val(w, "too many queries", 500)
    }
    let mutable buf: bytes::Buffer = bytes::Buffer {}
    fmt::fprintf(&buf, ")]}'\n")
    let mutable end = ""
    if qs.length() > 1 {
        fmt::fprintf(&buf, "[")
        end = "]"
    }
    let mutable sep = ""
    for q in qs {
        fmt::fprintf(&buf, "%s[", sep)
        if strings::has_prefix(q, "change:") {
            let (mutable reply, mutable ok) = s.reply[req.url.path + strings::trim_prefix(q, "change:")]
            if ok {
                if reply.json != nil {
                    let (mutable body, mutable err) = json::marshal(reply.json)
                    if err != nil {
                        dief("%v", err)
                    }
                    reply.body = ")]}'\n" + (body as string)
                }
                let mutable body_1 = reply.body
                let mutable i = strings::index(body_1, "\n")
                if i > 0 {
                    body_1 = body_1[i + 1..]
                }
                fmt::fprintf(&buf, "%s", body_1)
            }
        }
        fmt::fprintf(&buf, "]")
        sep = ","
    }
    fmt::fprintf(&buf, "%s", end)
    w.write(buf.bytes())
}

export function test_usage(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    test_main_died(t)
    test_printed_stderr(t, "Usage: git-codereview <command>")
    test_main_died(t, "not-a-command")
    test_printed_stderr(t, "Usage: git-codereview <command>")
    test_main_died(t, "mail", "-not-a-flag")
    test_printed_stderr(t, "flag provided but not defined")
}
