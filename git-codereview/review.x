module main

import bytes
import flag
import fmt
import io
import os
import os.exec
import strconv
import strings
import time

let mutable flags: &flag::FlagSet
let verbose = new(Count)
let no_run = new(boolean)

const PROG_NAME = "git-codereview"

// makeChange returns inverse of noRun for readability.
function make_change() -> boolean {
    return not *no_run
}

function init_flags() {
    flags = flag::new_flag_set("", flag::EXIT_ON_ERROR)
    flags.usage = function() {
        fmt::fprintf(stderr(), USAGE, PROG_NAME, PROG_NAME)
        exit(2)
    }
    flags.set_output(stderr())
    flags.bool_var(no_run, "n", false, "print but do not run commands")
    flags.var(verbose, "v", "report commands")
}

const GLOBAL_FLAGS = "[-n] [-v]"

const USAGE = ("Usage: %s <command> " + GLOBAL_FLAGS) + "\n\nUse \"%s help\" for a list of commands.\n"

const HELP = ("Usage: %s <command> " + GLOBAL_FLAGS) + "\n\nGit-codereview is a git helper command for managing pending commits\nagainst an upstream server, typically a Gerrit server.\n\nThe -n flag prints commands that would make changes but does not run them.\nThe -v flag prints those commands as they run.\n\nAvailable commands:\n\n\tbranchpoint\n\tchange [name]\n\tchange NNNN[/PP]\n\tgofmt [-l]\n\thelp\n\thooks\n\tmail [-r reviewer,...] [-cc mail,...] [options] [commit]\n\tpending [-c] [-g] [-l] [-s]\n\trebase-work\n\treword [commit...]\n\tsubmit [-i | commit...]\n\tsync\n\tsync-branch [-continue]\n\nSee https://pkg.go.dev/golang.org/x/review/git-codereview\nfor the full details of each command.\n"

function main() {
    init_flags()
    if os::args.length() < 2 {
        flags.usage()
        exit(2)
    }
    let (mutable command, mutable args) = (os::args[1], os::args[2..])
    let mutable cmd: ([string]) -> unit = nil
    when command is {
        _ => {
            flags.usage()
            exit(2)
        }
        "help" => {
            fmt::fprintf(stdout(), HELP, PROG_NAME)
            return
        }
        "hooks" => {
            install_hook(args, false)
            return
        }
        "branchpoint" => {
            cmd = cmd_branchpoint
        }
        "change" => {
            cmd = cmd_change
        }
        "gofmt" => {
            cmd = cmd_gofmt
        }
        "hook-invoke" => {
            cmd = cmd_hook_invoke
        }
        "mail" | "m" => {
            cmd = cmd_mail
        }
        "pending" => {
            cmd = cmd_pending
        }
        "rebase-work" => {
            cmd = cmd_rebase_work
        }
        "reword" => {
            cmd = cmd_reword
        }
        "submit" => {
            cmd = cmd_submit
        }
        "sync" => {
            cmd = cmd_sync
        }
        "sync-branch" => {
            cmd = cmd_sync_branch
        }
        "test-loadAuth" => {
            cmd = function(_: [string]) {
                load_auth()
            }
        }
    }
    if have_gerrit() {
        let mutable hook_args: [string] = nil
        for arg in args {
            when arg is {
                "-n" | "-v" => {
                    hook_args = hook_args.appending(arg)
                }
            }
        }
        install_hook(hook_args, true)
    }
    cmd(args)
}

function expect_zero_args(mutable args: [string], mutable command: string) {
    flags.parse(args)
    if flags.args().length() > 0 {
        fmt::fprintf(stderr(), "Usage: %s %s %s\n", PROG_NAME, command, GLOBAL_FLAGS)
        exit(2)
    }
}

function set_english_locale(mutable cmd: &exec::Cmd) {
    if cmd.env == nil {
        cmd.env = os::environ()
    }
    cmd.env = cmd.env.appending("LC_ALL=C")
}

function run(mutable command: string, mutable args: [string]...) {
    {
        let mutable err = run_err(command, args...)
        if err != nil {
            if *verbose == 0 {
                fmt::fprintf(stderr(), "(running: %s)\n", command_string(command, args))
            }
            dief("%v", err)
        }
    }
}

function run_err(mutable command: string, mutable args: [string]...) -> Error {
    return run_dir_err(".", command, args...)
}

let mutable run_log_trap: [string]

function run_dir_err(mutable dir: string, mutable command: string, mutable args: [string]...) -> Error {
    if *no_run or (*verbose == 1) {
        fmt::fprintln(stderr(), command_string(command, args))
    } else if *verbose > 1 {
        let mutable start = time::now()
        defer function() {
            fmt::fprintf(stderr(), "%s # %.3fs\n", command_string(command, args), time::since(start).seconds())
        }()
    }
    if *no_run {
        return nil
    }
    if run_log_trap != nil {
        run_log_trap = run_log_trap.appending(strings::trim_space((command + " ") + strings::join(args, " ")))
    }
    let mutable cmd = exec::command(command, args...)
    cmd.stdin = os::stdin
    cmd.stdout = stdout()
    cmd.stderr = stderr()
    if dir != "." {
        cmd.dir = dir
    }
    set_english_locale(cmd)
    return cmd.run()
}

// cmdOutput runs the command line, returning its output.
// If the command cannot be run or does not exit successfully,
// cmdOutput dies.
//
// NOTE: cmdOutput must be used only to run commands that read state,
// not for commands that make changes. Commands that make changes
// should be run using runDirErr so that the -v and -n flags apply to them.
function cmd_output(mutable command: string, mutable args: [string]...) -> string {
    return cmd_output_dir(".", command, args...)
}

// cmdOutputDir runs the command line in dir, returning its output.
// If the command cannot be run or does not exit successfully,
// cmdOutput dies.
//
// NOTE: cmdOutput must be used only to run commands that read state,
// not for commands that make changes. Commands that make changes
// should be run using runDirErr so that the -v and -n flags apply to them.
function cmd_output_dir(mutable dir: string, mutable command: string, mutable args: [string]...) -> string {
    let (mutable s, mutable err) = cmd_output_dir_err(dir, command, args...)
    if err != nil {
        fmt::fprintf(stderr(), "%v\n%s\n", command_string(command, args), s)
        dief("%v", err)
    }
    return s
}

// cmdOutputErr runs the command line in dir, returning its output
// and any error results.
//
// NOTE: cmdOutputErr must be used only to run commands that read state,
// not for commands that make changes. Commands that make changes
// should be run using runDirErr so that the -v and -n flags apply to them.
function cmd_output_err(mutable command: string, mutable args: [string]...) -> (string, Error) {
    return cmd_output_dir_err(".", command, args...)
}

// cmdOutputDirErr runs the command line in dir, returning its output
// and any error results.
//
// NOTE: cmdOutputDirErr must be used only to run commands that read state,
// not for commands that make changes. Commands that make changes
// should be run using runDirErr so that the -v and -n flags apply to them.
function cmd_output_dir_err(mutable dir: string, mutable command: string, mutable args: [string]...) -> (string, Error) {
    if *verbose > 1 {
        let mutable start = time::now()
        defer function() {
            fmt::fprintf(stderr(), "%s # %.3fs\n", command_string(command, args), time::since(start).seconds())
        }()
    }
    let mutable cmd = exec::command(command, args...)
    if dir != "." {
        cmd.dir = dir
    }
    set_english_locale(cmd)
    let (mutable b, mutable err) = cmd.combined_output()
    return ((b as string), err)
}

// trim is shorthand for strings.TrimSpace.
function trim(mutable text: string) -> string {
    return strings::trim_space(text)
}

// trimErr applies strings.TrimSpace to the result of cmdOutput(Dir)Err,
// passing the error along unmodified.
function trim_err(mutable text: string, mutable err: Error) -> (string, Error) {
    return (strings::trim_space(text), err)
}

// lines returns the lines in text.
function lines(mutable text: string) -> [string] {
    let mutable out = strings::split(text, "\n")
    {
        let mutable n = out.length() - 1
        if (n >= 0) and (out[n] == "") {
            out = out[..<n]
        }
    }
    return out
}

// nonBlankLines returns the non-blank lines in text.
function non_blank_lines(mutable text: string) -> [string] {
    let mutable out: [string] = nil
    for s in lines(text) {
        if strings::trim_space(s) != "" {
            out = out.appending(s)
        }
    }
    return out
}

function command_string(mutable command: string, mutable args: [string]) -> string {
    return strings::join(([string]) { command }.extend(args), " ")
}

function dief(mutable format: string, mutable args: [any]...) {
    printf(format, args...)
    exit(1)
}

let mutable exit_trap: () -> unit

function exit(mutable code: integer) {
    if exit_trap != nil {
        exit_trap()
    }
    os::exit(code)
}

function verbosef(mutable format: string, mutable args: [any]...) {
    if *verbose > 0 {
        printf(format, args...)
    }
}

let mutable stdout_trap: &bytes::Buffer
let mutable stderr_trap: &bytes::Buffer

function stdout() -> io::Writer {
    if stdout_trap != nil {
        return stdout_trap
    }
    return os::stdout
}

function stderr() -> io::Writer {
    if stderr_trap != nil {
        return stderr_trap
    }
    return os::stderr
}

function printf(mutable format: string, mutable args: [any]...) {
    fmt::fprintf(stderr(), "%s: %s\n", PROG_NAME, fmt::sprintf(format, args...))
}

// count is a flag.Value that is like a flag.Bool and a flag.Int.
// If used as -name, it increments the count, but -name=x sets the count.
// Used for verbose flag -v.
type Count = integer

export function (mutable c: &Count).string() -> string {
    return fmt::sprint(((*c) as integer))
}

export function (mutable c: &Count).set(mutable s: string) -> Error {
    when s is {
        "true" => {
            *c += 1
        }
        "false" => {
            *c = 0
        }
        _ => {
            let (mutable n, mutable err) = strconv::atoi(s)
            if err != nil {
                return fmt::errorf("invalid count %q", s)
            }
            *c = (n as Count)
        }
    }
    return nil
}

export function (mutable c: &Count).is_bool_flag() -> boolean {
    return true
}
