// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import fmt
import strings
import time

function cmd_submit(mutable args: [string]) {
    let mutable interactive: boolean = false
    flags.bool_var(&interactive, "i", false, "interactively select commits to submit")
    flags.usage = function() {
        fmt::fprintf(stderr(), "Usage: %s submit %s [-i | commit...]\n", PROG_NAME, GLOBAL_FLAGS)
        exit(2)
    }
    flags.parse(args)
    if interactive and (flags.n_arg() > 0) {
        flags.usage()
        exit(2)
    }
    let mutable b = current_branch()
    let mutable cs: [&Commit] = nil
    if interactive {
        let mutable hashes = submit_hashes(b)
        if hashes.length() == 0 {
            printf("nothing to submit")
            return
        }
        for hash in hashes {
            cs = cs.appending(b.commit_by_rev("submit", hash))
        }
    } else {
        {
            let mutable args_1 = flags.args()
            if args_1.length() >= 1 {
                for arg in args_1 {
                    cs = cs.appending(b.commit_by_rev("submit", arg))
                }
            } else {
                cs = cs.appending(b.default_commit("submit", "must specify commit on command line or use submit -i"))
            }
        }
    }
    check_staged("submit")
    check_unstaged("submit")
    let mutable g: &GerritChange = nil
    for c in cs {
        printf("submitting %s %s", c.short_hash, c.subject)
        g = submit(b, c)
    }
    run("git", "fetch", "-q")
    if (cs.length() == 1) and (b.pending().length() == 1) {
        {
            let mutable err = run_err("git", "checkout", "-q", "-B", b.name, g.current_revision, "--")
            if err != nil {
                dief(("submit succeeded, but cannot sync local branch\n" + "\trun 'git codereview sync' to sync, or\n") + "\trun 'git branch -D %s; git change master; git codereview sync' to discard local branch", b.name)
            }
        }
    } else {
        printf("submit succeeded; run 'git codereview sync' to sync")
    }
}

// submit submits a single commit c on branch b and returns the
// GerritChange for the submitted change. It dies if the submit fails.
function submit(mutable b: &Branch, mutable c: &Commit) -> &GerritChange {
    if strings::contains(strings::to_lower(c.message), "do not submit") {
        dief("%s: CL says DO NOT SUBMIT", c.short_hash)
    }
    let (mutable g, mutable err) = b.gerrit_change(c, "LABELS", "CURRENT_REVISION")
    if err != nil {
        dief("%v", err)
    }
    {
        err = submit_check(g)
        if err != nil {
            dief("cannot submit: %v", err)
        }
    }
    if c.hash != g.current_revision {
        run("git", "push", "-q", "origin", b.push_spec(c))
        (g, err) = b.gerrit_change(c, "LABELS", "CURRENT_REVISION")
        if err != nil {
            dief("%v", err)
        }
    }
    if *no_run {
        printf("stopped before submit")
        return g
    }
    {
        let mutable err_1 = gerrit_api(("/a/changes/" + full_change_id(b, c)) + "/submit", ("{\"wait_for_merge\": true}" as [byte]), nil)
        if err_1 != nil {
            dief("cannot submit: %v", err_1)
        }
    }
    const STEPS = 6
    const MAX = 2 * time::SECOND
    {
        let mutable i = 0
        while i < STEPS {
            time::sleep((MAX * (1 << ((i + 1) as uint))) / (1 << STEPS))
            (g, err) = b.gerrit_change(c, "LABELS", "CURRENT_REVISION")
            if err != nil {
                dief("waiting for merge: %v", err)
            }
            if g.status != "SUBMITTED" {
                break
            }
            i += 1
        }
    }
    when g.status is {
        _ => {
            dief("submit error: unexpected post-submit Gerrit change status %q", g.status)
        }
        "MERGED" => {
        }
        "SUBMITTED" => {
            dief("cannot submit: timed out waiting for change to be submitted by Gerrit")
        }
    }
    return g
}

// submitCheck checks that g should be submittable. This is
// necessarily a best-effort check.
//
// g must have the "LABELS" option.
function submit_check(mutable g: &GerritChange) -> Error {
    when g.status is {
        _ => {
            return fmt::errorf("unexpected Gerrit change status %q", g.status)
        }
        "NEW" | "SUBMITTED" => {
        }
        "MERGED" => {
            return fmt::errorf("change already submitted, run 'git codereview sync'")
        }
        "ABANDONED" => {
            return fmt::errorf("change abandoned")
        }
    }
    for name in g.label_names() {
        let mutable label_ = g.labels[name]
        if label_.optional {
            continue
        }
        if label_.rejected != nil {
            return fmt::errorf("change has %s rejection", name)
        }
        if label_.approved == nil {
            return fmt::errorf("change missing %s approval", name)
        }
    }
    return nil
}

// submitHashes interactively prompts for commits to submit.
function submit_hashes(mutable b: &Branch) -> [string] {
    let mutable pending = b.pending()
    for c in pending {
        (c.g, c.gerr) = b.gerrit_change(c, "CURRENT_REVISION", "LABELS", "DETAILED_LABELS")
        if c.g == nil {
            c.g = &GerritChange {}
        }
    }
    let mutable script: bytes::Buffer = bytes::Buffer {}
    {
        let mutable i = pending.length() - 1
        while i >= 0 {
            let mutable c_1 = pending[i]
            if c_1.g.id == "" {
                fmt::fprintf(&script, "# change not on Gerrit:\n#")
            } else {
                {
                    let mutable err = submit_check(c_1.g)
                    if err != nil {
                        fmt::fprintf(&script, "# %v:\n#", err)
                    }
                }
            }
            format_commit(&script, c_1, true)
            i -= 1
        }
    }
    fmt::fprintf(&script, "\n# The above commits will be submitted in order from top to bottom\n# when you exit the editor.\n#\n# These lines can be re-ordered, removed, and commented out.\n#\n# If you remove all lines, the submit will be aborted.\n")
    let mutable final = editor(script.string())
    let mutable hashes: [string] = nil
    for line in lines(final) {
        let mutable line_1 = strings::trim_space(line)
        if (line_1.length() == 0) or (line_1[0] == '#') {
            continue
        }
        {
            let mutable i_1 = strings::index(line_1, " ")
            if i_1 >= 0 {
                line_1 = line_1[..<i_1]
            }
        }
        hashes = hashes.appending(line_1)
    }
    return hashes
}
