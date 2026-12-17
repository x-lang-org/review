// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import fmt
import os
import path.filepath
import regexp
import strconv
import strings

let mutable commit_msg: string

let mutable change_auto: boolean

let mutable change_quick: boolean

let mutable change_signoff: boolean

function cmd_change(mutable args: [string]) {
    flags.string_var(&commit_msg, "m", "", "specify a commit message")
    flags.bool_var(&change_auto, "a", false, "add changes to any tracked files")
    flags.bool_var(&change_quick, "q", false, "do not edit pending commit msg")
    flags.bool_var(&change_signoff, "s", false, "add a Signed-off-by trailer at the end of the commit message")
    flags.parse(args)
    if flags.args().length() > 1 {
        fmt::fprintf(stderr(), "Usage: %s change %s [-a] [-m msg] [-q] [branch]\n", PROG_NAME, GLOBAL_FLAGS)
        exit(2)
    }
    {
        let (_, mutable err) = cmd_output_err("git", "rev-parse", "--abbrev-ref", "MERGE_HEAD")
        if err == nil {
            die_pending_merge("change")
        }
    }
    {
        let (_, mutable err_1) = os::stat(filepath::join(git_path_dir(), "rebase-merge"))
        if err_1 == nil {
            dief("cannot change: found pending rebase or sync")
        }
    }
    let mutable target = flags.arg(0)
    if target != "" {
        checkout_or_create(target)
        let mutable b = current_branch()
        if has_staged_changes() and not b.has_pending_commit() {
            commit_changes(false)
        }
        b.check()
        return
    }
    let mutable b_1 = current_branch()
    let mutable amend = b_1.has_pending_commit()
    if amend {
        b_1.default_commit("amend change", "")
    }
    commit_changes(amend)
    b_1.loaded_pending = false
    b_1.check()
}

function (mutable b: &Branch).check() {
    let (mutable staged, mutable unstaged, _) = local_changes()
    if (staged.length() == 0) and (unstaged.length() == 0) {
        b.load_pending()
        {
            let mutable n = b.commits_behind()
            if n > 0 {
                printf("warning: %d commit%s behind %s; run 'git codereview sync' to update.", n, suffix(n, "s"), b.origin_branch())
            }
        }
    }
}

let mutable test_commit_msg: string

function commit_changes(mutable amend: boolean) {
    hook_gofmt()
    if (has_unstaged_changes() and not has_staged_changes()) and not change_auto {
        printf("warning: unstaged changes and no staged changes; use 'git add' or 'git change -a'")
    }
    let mutable commit = function(mutable amend_1: boolean) {
        let mutable args = ([string]) { "commit", "-q", "--allow-empty" }
        if amend_1 {
            args = args.appending("--amend")
            if change_quick {
                args = args.appending("--no-edit")
            }
        }
        if commit_msg != "" {
            args = args.appending("-m").appending(commit_msg)
        } else if test_commit_msg != "" {
            args = args.appending("-m").appending(test_commit_msg)
        }
        if change_auto {
            args = args.appending("-a")
        }
        if change_signoff {
            args = args.appending("-s")
        }
        run("git", args...)
    }
    commit(amend)
    while not commit_message_ok() {
        fmt::print("re-edit commit message (y/n)? ")
        if not scan_yes() {
            break
        }
        commit(true)
    }
    printf("change updated.")
}

function checkout_or_create(mutable target: string) {
    let (mutable cl, mutable ps, mutable is_cl) = parse_cl(target)
    if is_cl {
        let mutable what = "CL"
        if not have_gerrit() and have_git_hub() {
            what = "PR"
            if ps != "" {
                dief("change PR syntax is NNN not NNN.PP")
            }
        }
        if (what == "CL") and not have_gerrit() {
            dief("cannot change to a CL without gerrit")
        }
        if has_staged_changes() or has_unstaged_changes() {
            dief("cannot change to a %s with uncommitted work", what)
        }
        checkout_cl(what, cl, ps)
        return
    }
    if strings::to_upper(target) == "HEAD" {
        dief("invalid branch name %q: ref name HEAD is reserved for git.", target)
    }
    for b in local_branches() {
        if b.name == target {
            run("git", "checkout", "-q", target)
            printf("changed to branch %v.", target)
            return
        }
    }
    for name in origin_branches() {
        if name == ("origin/" + target) {
            run("git", "checkout", "-q", "-t", "-b", target, name)
            printf("created branch %v tracking %s.", target, name)
            return
        }
    }
    if strings::contains(target, ".") {
        dief("invalid branch name %v: branch names with dots are reserved for git-codereview.", target)
    }
    let mutable b_1 = current_branch()
    let mutable branchpoint = "HEAD"
    if b_1.has_pending_commit() {
        fmt::fprintf(stderr(), "warning: pending changes on %s are not copied to new branch %s\n", b_1.name, target)
        branchpoint = b_1.branchpoint()
    }
    let mutable origin = b_1.origin_branch()
    run("git", "checkout", "-q", "-b", target, branchpoint)
    run("git", "branch", "-q", "--set-upstream-to", origin)
    printf("created branch %v tracking %s.", target, origin)
}

// Checkout the patch set of the given CL. When patch set is empty, use the latest.
function checkout_cl(mutable what: string, mutable cl: string, mutable ps: string) {
    if (what == "CL") and (ps == "") {
        let (mutable change, mutable err) = read_gerrit_change(cl + "?o=CURRENT_REVISION")
        if err != nil {
            dief("cannot change to CL %s: %v", cl, err)
        }
        let (mutable rev, mutable ok) = change.revisions[change.current_revision]
        if not ok {
            dief("cannot change to CL %s: invalid current revision from gerrit", cl)
        }
        ps = strconv::itoa(rev.number)
    }
    let mutable ref: string = ""
    if what == "CL" {
        let mutable group: string = ""
        if cl.length() > 1 {
            group = cl[cl.length() - 2..]
        } else {
            group = "0" + cl
        }
        cl = fmt::sprintf("%s/%s", cl, ps)
        ref = fmt::sprintf("refs/changes/%s/%s", group, cl)
    } else {
        ref = fmt::sprintf("pull/%s/head", cl)
    }
    let mutable err_1 = run_err("git", "fetch", "-q", "origin", ref)
    if err_1 != nil {
        dief("cannot change to %v %s: %v", what, cl, err_1)
    }
    err_1 = run_err("git", "checkout", "-q", "FETCH_HEAD")
    if err_1 != nil {
        dief("cannot change to %s %s: %v", what, cl, err_1)
    }
    if *no_run {
        return
    }
    let (mutable subject, _tmp) = trim_err(cmd_output_err("git", "log", "--format=%s", "-1"))
    err_1 = _tmp
    if err_1 != nil {
        printf("changed to %s %s.", what, cl)
        dief("cannot read change subject from git: %v", err_1)
    }
    printf("changed to %s %s.\n\t%s", what, cl, subject)
}

let parse_clre = regexp::must_compile("^([0-9]+)(?:/([0-9]+))?$")

// parseCL validates and splits the CL number and patch set (if present).
function parse_cl(mutable arg: string) -> (string, string, boolean) {
    let mutable m = parse_clre.find_string_submatch(arg)
    if m.length() == 0 {
        return ("", "", false)
    }
    return (m[1], m[2], true)
}

let message_re = regexp::must_compile("^(\\[[a-zA-Z0-9.-]+\\] )?[a-zA-Z0-9-_/,. ]+: ")

function commit_message_ok() -> boolean {
    let mutable body = cmd_output("git", "log", "--format=format:%B", "-n", "1")
    let mutable ok = true
    if not message_re.match_string(body) {
        fmt::print(COMMIT_MESSAGE_WARNING)
        ok = false
    }
    return ok
}

const COMMIT_MESSAGE_WARNING = "\nYour CL description appears not to use the standard form.\n\nThe first line of your change description is conventionally a one-line summary\nof the change, prefixed by the primary affected package, and is used as the\nsubject for code review mail; the rest of the description elaborates.\n\nExamples:\n\n\tencoding/rot13: new package\n\n\tmath: add IsInf, IsNaN\n\n\tnet: fix cname in LookupHost\n\n\tunicode: update to Unicode 5.0.2\n\n"

function scan_yes() -> boolean {
    let mutable s: string = ""
    fmt::scan(&s)
    return strings::has_prefix(strings::to_lower(s), "y")
}
