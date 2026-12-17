// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import flag
import fmt
import os
import os.exec
import path.filepath
import sort
import strings

let mutable gofmt_list: boolean

function cmd_gofmt(mutable args: [string]) {
    flags.bool_var(&gofmt_list, "l", false, "list files that need to be formatted")
    flags.parse(args)
    if flag::args().length() > 0 {
        fmt::fprintf(stderr(), "Usage: %s gofmt %s [-l]\n", PROG_NAME, GLOBAL_FLAGS)
        exit(2)
    }
    let mutable f = GOFMT_COMMAND
    if not gofmt_list {
        f |= GOFMT_WRITE
    }
    let (mutable files, mutable stderr_1) = run_gofmt(f)
    if gofmt_list {
        let mutable w = stdout()
        for file in files {
            fmt::fprintf(w, "%s\n", file)
        }
    }
    if stderr_1 != "" {
        dief("gofmt reported errors:\n\t%s", strings::replace(strings::trim_space(stderr_1), "\n", "\n\t", -1))
    }
}

const GOFMT_PRE_COMMIT = 1 << 0
const GOFMT_COMMAND = 1 << 1
const GOFMT_WRITE = 1 << 2

// runGofmt runs the external gofmt command over modified files.
//
// The definition of "modified files" depends on the bit flags.
// If gofmtPreCommit is set, then runGofmt considers *.go files that
// differ between the index (staging area) and the branchpoint
// (the latest commit before the branch diverged from upstream).
// If gofmtCommand is set, then runGofmt considers all those files
// in addition to files with unstaged modifications.
// It never considers untracked files.
//
// As a special case for the main repo (but applied everywhere)
// *.go files under a top-level test directory are excluded from the
// formatting requirement, except run.go and those in test/bench/.
//
// If gofmtWrite is set (only with gofmtCommand, meaning this is 'git gofmt'),
// runGofmt replaces the original files with their formatted equivalents.
// Git makes this difficult. In general the file in the working tree
// (the local file system) can have unstaged changes that make it different
// from the equivalent file in the index. To help pass the precommit hook,
// 'git gofmt'  must make it easy to update the files in the index.
// One option is to run gofmt on all the files of the same name in the
// working tree and leave it to the user to sort out what should be staged
// back into the index. Another is to refuse to reformat files for which
// different versions exist in the index vs the working tree. Both of these
// options are unsatisfying: they foist busy work onto the user,
// and it's exactly the kind of busy work that a program is best for.
// Instead, when runGofmt finds files in the index that need
// reformatting, it reformats them there, bypassing the working tree.
// It also reformats files in the working tree that need reformatting.
// For both, only files modified since the branchpoint are considered.
// The result should be that both index and working tree get formatted
// correctly and diffs between the two remain meaningful (free of
// formatting distractions). Modifying files in the index directly may
// surprise Git users, but it seems the best of a set of bad choices, and
// of course those users can choose not to use 'git gofmt'.
// This is a bit more work than the other git commands do, which is
// a little worrying, but the choice being made has the nice property
// that if 'git gofmt' is interrupted, a second 'git gofmt' will put things into
// the same state the first would have.
//
// runGofmt returns a list of files that need (or needed) reformatting.
// If gofmtPreCommit is set, the names always refer to files in the index.
// If gofmtCommand is set, then a name without a suffix (see below)
// refers to both the copy in the index and the copy in the working tree
// and implies that the two copies are identical. Otherwise, in the case
// that the index and working tree differ, the file name will have an explicit
// " (staged)" or " (unstaged)" suffix saying which is meant.
//
// runGofmt also returns any standard error output from gofmt,
// usually indicating syntax errors in the Go source files.
// If gofmtCommand is set, syntax errors in index files that do not match
// the working tree show a " (staged)" suffix after the file name.
// The errors never use the " (unstaged)" suffix, in order to keep
// references to the local file system in the standard file:line form.
function run_gofmt(mutable flags_1: integer) -> ([string], string) {
    let mutable files: [string] = nil
    let (mutable pwd, mutable err) = os::getwd()
    if err != nil {
        dief("%v", err)
    }
    pwd = filepath::clean(pwd)
    if not strings::has_suffix(pwd, (filepath::SEPARATOR as string)) {
        pwd += (filepath::SEPARATOR as string)
    }
    let mutable b = current_branch()
    let mutable repo = repo_root()
    if not strings::has_suffix(repo, (filepath::SEPARATOR as string)) {
        repo += (filepath::SEPARATOR as string)
    }
    let mutable branchpt = "HEAD"
    if b.origin_branch() != "" {
        let mutable is_branch_tag_move = strings::contains(cmd_output("git", "branch", "-r", "--contains", b.full_name()), "origin/")
        if not is_branch_tag_move {
            branchpt = b.branchpoint()
        }
    }
    let mutable index_files = add_root(repo, filter(gofmt_required, non_blank_lines(cmd_output("git", "diff", "--name-only", "--diff-filter=ACM", "--cached", branchpt, "--"))))
    let mutable local_files = add_root(repo, filter(gofmt_required, non_blank_lines(cmd_output("git", "diff", "--name-only", "--diff-filter=ACM"))))
    let mutable local_files_map = string_map(local_files)
    let mutable is_unstaged = function(mutable file: string) -> boolean {
        return local_files_map[file]
    }
    if (index_files.length() == 0) and (((flags_1 & GOFMT_COMMAND) == 0) or (local_files.length() == 0)) {
        return (files, "")
    }
    let mutable need_temp = filter(is_unstaged, index_files)
    let mutable temp_to_file = ({string: string})::new()
    let mutable file_to_temp = ({string: string})::new()
    let mutable cleanup = function() {
    }
    if need_temp.length() > 0 {
        while need_temp.length() > 0 {
            let mutable n = need_temp.length()
            if n > 25 {
                n = 25
            }
            let mutable args = ([string]) { "checkout-index", "--temp", "--" }
            args = args.extend(need_temp[..<n])
            for line in non_blank_lines(cmd_output_dir(repo, "git", args...)) {
                let mutable i = strings::index(line, "\t")
                if i < 0 {
                    continue
                }
                let (mutable temp, mutable file_1) = (line[..<i], line[i + 1..])
                temp = filepath::join(repo, temp)
                file_1 = filepath::join(repo, file_1)
                temp_to_file[temp] = file_1
                file_to_temp[file_1] = temp
            }
            need_temp = need_temp[n..]
        }
        cleanup = function() {
            for temp_1 in temp_to_file.keys() {
                os::remove(temp_1)
            }
            temp_to_file = nil
        }
        defer cleanup()
    }
    let mutable dief_1 = function(mutable format: string, mutable args_1: [any]...) {
        cleanup()
        dief(format, args_1...)
    }
    let mutable args_2 = ([string]) { "-l" }
    if (flags_1 & GOFMT_WRITE) != 0 {
        args_2 = args_2.appending("-w")
    }
    for file_2 in index_files {
        if is_unstaged(file_2) {
            args_2 = args_2.appending(file_to_temp[file_2])
        } else {
            args_2 = args_2.appending(strings::trim_prefix(file_2, pwd))
        }
    }
    if (flags_1 & GOFMT_COMMAND) != 0 {
        args_2 = args_2.extend(local_files)
    }
    if *verbose > 1 {
        fmt::fprintln(stderr(), command_string("gofmt", args_2))
    }
    let mutable cmd = exec::command("gofmt", args_2...)
    let mutable stdout_1: bytes::Buffer = bytes::Buffer {}
    let mutable stderr_1: bytes::Buffer = bytes::Buffer {}
    cmd.stdout = &stdout_1
    cmd.stderr = &stderr_1
    err = cmd.run()
    if (stderr_1.len() == 0) and (err != nil) {
        dief_1("invoking gofmt: %v", err)
    }
    files = lines(stdout_1.string())
    if (flags_1 & GOFMT_WRITE) != 0 {
        let mutable add = ([string]) { "add" }
        let mutable write_1 = ([string]) { "hash-object", "-w", "--" }
        let mutable update_index = ([string])::with_length(0)
        for file_3 in files {
            {
                let mutable real_1 = temp_to_file[file_3]
                if real_1 != "" {
                    write_1 = write_1.appending(file_3)
                    update_index = update_index.appending(strings::trim_prefix(real_1, repo))
                } else if not is_unstaged(file_3) {
                    add = add.appending(file_3)
                }
            }
        }
        if add.length() > 1 {
            run("git", add...)
        }
        if update_index.length() > 0 {
            let mutable hashes = non_blank_lines(cmd_output("git", write_1...))
            if hashes.length() != (write_1.length() - 3) {
                dief_1("git hash-object -w did not write expected number of objects")
            }
            let mutable buf: bytes::Buffer = bytes::Buffer {}
            for (i_1, name) in update_index {
                fmt::fprintf(&buf, "100644 %s\t%s\n", hashes[i_1], name)
            }
            verbosef("git update-index --index-info")
            let mutable cmd_1 = exec::command("git", "update-index", "--index-info")
            cmd_1.stdin = &buf
            let (mutable out, mutable err_1) = cmd_1.combined_output()
            if err_1 != nil {
                dief_1("git update-index: %v\n%s", err_1, out)
            }
        }
    }
    for (i_2, file_4) in files {
        {
            let mutable real_2 = temp_to_file[file_4]
            if real_2 != "" {
                if (flags_1 & GOFMT_COMMAND) != 0 {
                    real_2 += " (staged)"
                }
                files[i_2] = strings::trim_prefix(real_2, pwd)
            } else if is_unstaged(file_4) {
                files[i_2] = strings::trim_prefix(file_4 + " (unstaged)", pwd)
            }
        }
    }
    let mutable text = "\n" + stderr_1.string()
    for (temp_2, file_5) in temp_to_file {
        if (flags_1 & GOFMT_COMMAND) != 0 {
            file_5 += " (staged)"
        }
        text = strings::replace(text, ("\n" + temp_2) + ":", ("\n" + strings::trim_prefix(file_5, pwd)) + ":", -1)
    }
    for file_6 in local_files {
        text = strings::replace(text, ("\n" + file_6) + ":", ("\n" + strings::trim_prefix(file_6, pwd)) + ":", -1)
    }
    text = text[1..]
    sort::strings(files)
    return (files, text)
}

// gofmtRequired reports whether the specified file should be checked
// for gofmt'dness by the pre-commit hook.
// The file name is relative to the repo root.
function gofmt_required(mutable file: string) -> boolean {
    if not strings::has_suffix(file, ".go") {
        return false
    }
    if strings::has_prefix(file, "vendor/") or strings::contains(file, "/vendor/") {
        return false
    }
    if strings::has_prefix(file, "testdata/") or strings::contains(file, "/testdata/") {
        return false
    }
    if not strings::has_prefix(file, "test/") {
        return true
    }
    return strings::has_prefix(file, "test/bench/") or (file == "test/run.go")
}

// stringMap returns a map m such that m[s] == true if s was in the original list.
function string_map(mutable list: [string]) -> {string: boolean} {
    let mutable m = ({string: boolean})::new()
    for x in list {
        m[x] = true
    }
    return m
}

// filter returns the elements in list satisfying f.
function filter(mutable f: (string) -> boolean, mutable list: [string]) -> [string] {
    let mutable out: [string] = nil
    for x in list {
        if f(x) {
            out = out.appending(x)
        }
    }
    return out
}

function add_root(mutable root: string, mutable list: [string]) -> [string] {
    let mutable out: [string] = nil
    for x in list {
        out = out.appending(filepath::join(root, x))
    }
    return out
}
