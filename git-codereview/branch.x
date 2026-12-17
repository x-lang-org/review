// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import fmt
import net.url
import os
import os.exec
import path.filepath
import regexp
import runtime
import strings

// Branch describes a Git branch.
export struct Branch {
    export name: string,
    export current: boolean,
    loaded_pending: boolean,
    origin_branch_field: string,
    commits_ahead: integer,
    branchpoint_field: string,
    pending_field: [&Commit],
    config_field: {string: string},
}

// A Commit describes a single pending commit on a Git branch.
export struct Commit {
    export hash: string,
    export short_hash: string,
    export parent: string,
    export parents: [string],
    export tree: string,
    export message: string,
    export subject: string,
    export change_id: string,
    export author_name: string,
    export author_email: string,
    export author_date: string,
    g: &GerritChange,
    gerr: Error,
    committed: [string],
}

// HasParent reports whether hash appears in c.Parents.
export function (mutable c: &Commit).has_parent(mutable hash: string) -> boolean {
    for p in c.parents {
        if p == hash {
            return true
        }
    }
    return false
}

// Config returns the configuration for the branch.
export function (mutable b: &Branch).config() -> {string: string} {
    if b.config_field != nil {
        return b.config_field
    }
    let mutable cfg_text: string = ""
    if b.current {
        let (mutable data, _) = os::read_file(filepath::join(repo_root(), "codereview.cfg"))
        cfg_text = (data as string)
    } else {
        let (mutable out, mutable err) = cmd_output_dir_err(repo_root(), "git", "show", b.name + ":codereview.cfg")
        if err == nil {
            cfg_text = out
        }
    }
    let (mutable cfg, mutable err_1) = parse_config(cfg_text)
    if err_1 != nil {
        verbosef("failed to load config for branch %v: %v", b.name, err_1)
        cfg = ({string: string})::new()
    }
    b.config_field = cfg
    return b.config_field
}

// CurrentBranch returns the current branch.
export function current_branch() -> &Branch {
    let mutable name = strings::trim_prefix(trim(cmd_output("git", "rev-parse", "--abbrev-ref", "HEAD")), "heads/")
    return &Branch { name: name, current: true }
}

// DetachedHead reports whether branch b corresponds to a detached HEAD
// (does not have a real branch name).
export function (mutable b: &Branch).detached_head() -> boolean {
    return b.name == "HEAD"
}

// NeedOriginBranch exits with an error message
// if the origin branch is unknown.
// The cmd is the user command reported in the failure message.
export function (mutable b: &Branch).need_origin_branch(mutable cmd: string) {
    if b.origin_branch() == "" {
        let mutable why = ""
        if b.detached_head() {
            why = " (in detached HEAD mode)"
        }
        if (cmd == "<internal branchpoint>") and (exit_trap != nil) {
            panic("NeedOriginBranch")
        }
        dief("cannot %s: no origin branch%s", cmd, why)
    }
}

// OriginBranch returns the name of the origin branch that branch b tracks.
// The returned name is like "origin/master" or "origin/dev.garbage" or
// "origin/release-branch.go1.4".
export function (mutable b: &Branch).origin_branch() -> string {
    if b.origin_branch_field != "" {
        return b.origin_branch_field
    }
    let mutable cfg = b.config()["branch"]
    let mutable upstream = ""
    if cfg != "" {
        upstream = "origin/" + cfg
    }
    if not b.detached_head() {
        let mutable git_upstream = b.git_origin_branch()
        if upstream == "" {
            upstream = git_upstream
        }
        if upstream == "" {
            let mutable argv = ([string]) { "git", "rev-parse", "--abbrev-ref", "origin/main" }
            let mutable cmd = exec::command(argv[0], argv[1..]...)
            set_english_locale(cmd)
            {
                let mutable err = cmd.run()
                if err == nil {
                    upstream = "origin/main"
                } else {
                    upstream = "origin/master"
                }
            }
        }
        if (git_upstream != upstream) and b.current {
            exec::command("git", "branch", "-u", upstream).run()
        }
    }
    b.origin_branch_field = upstream
    return b.origin_branch_field
}

function (mutable b: &Branch).git_origin_branch() -> string {
    let mutable argv = ([string]) { "git", "rev-parse", "--abbrev-ref", b.name + "@{u}" }
    let mutable cmd = exec::command(argv[0], argv[1..]...)
    if runtime::GOOS == "windows" {
        let mutable envs = os::environ()
        envs = envs.appending("CYGWIN=noglob " + os::getenv("CYGWIN"))
        envs = envs.appending("MSYS=noglob " + os::getenv("MSYS"))
        cmd.env = envs
    }
    set_english_locale(cmd)
    let (mutable out, mutable err) = cmd.combined_output()
    if (err == nil) and (out.length() > 0) {
        return (bytes::trim_space(out) as string)
    }
    if strings::contains((out as string), "upstream configured") {
        return ""
    }
    fmt::fprintf(stderr(), "%v\n%s\n", command_string(argv[0], argv[1..]), out)
    dief("%v", err)
    panic("not reached")
}

export function (mutable b: &Branch).full_name() -> string {
    if b.name != "HEAD" {
        return "refs/heads/" + b.name
    }
    return b.name
}

// HasPendingCommit reports whether b has any pending commits.
export function (mutable b: &Branch).has_pending_commit() -> boolean {
    b.load_pending()
    return b.commits_ahead > 0
}

// Pending returns b's pending commits, newest first (children before parents).
export function (mutable b: &Branch).pending() -> [&Commit] {
    b.load_pending()
    return b.pending_field
}

// Branchpoint returns an identifier for the latest revision
// common to both this branch and its upstream branch.
export function (mutable b: &Branch).branchpoint() -> string {
    b.need_origin_branch("<internal branchpoint>")
    b.load_pending()
    return b.branchpoint_field
}

function git_hash(mutable expr: string) -> string {
    let (mutable out, mutable err) = cmd_output_err("git", "rev-parse", expr)
    if err != nil {
        dief("cannot resolve %s: %v\n%s", expr, err, out)
    }
    if strings::has_prefix(expr, "-") {
        dief("cannot resolve %s: invalid reference", expr)
    }
    return trim(out)
}

function (mutable b: &Branch).load_pending() {
    if b.loaded_pending {
        return
    }
    b.loaded_pending = true
    b.branchpoint_field = ""
    defer function() {
        if b.branchpoint_field == "" {
            b.branchpoint_field = git_hash("HEAD")
        }
    }()
    if b.detached_head() {
        return
    }
    let mutable origin = b.origin_branch()
    const NUM_FIELD = 9
    let mutable all = trim(cmd_output("git", "log", "--topo-order", "--format=format:%H%x00%h%x00%P%x00%T%x00%B%x00%s%x00%an%x00%ae%x00%at%x00", (origin + "..") + b.full_name(), "--"))
    let mutable fields = strings::split(all, "\x00")
    if fields.length() < NUM_FIELD {
        return
    }
    for (i, field) in fields {
        fields[i] = strings::trim_left(field, "\r\n")
    }
    {
        let mutable i_1 = 0
        label 'log:
        while (i_1 + NUM_FIELD) <= fields.length() {
            let mutable parents = strings::fields(fields[i_1 + 2])
            let mutable c = &Commit { hash: fields[i_1], short_hash: fields[i_1 + 1], parents: parents, tree: fields[i_1 + 3], message: fields[i_1 + 4], subject: fields[i_1 + 5], author_name: fields[i_1 + 6], author_email: fields[i_1 + 7], author_date: fields[i_1 + 8] }
            if c.parents.length() > 0 {
                c.parent = c.parents[0]
            }
            if c.parents.length() > 1 {
                for parent in c.parents {
                    if strings::contains(cmd_output("git", "branch", "-a", "--contains", parent), (" remotes/" + origin) + "\n") {
                        b.pending_field = b.pending_field.appending(c)
                        b.branchpoint_field = parent
                        break 'log
                    }
                }
            }
            for line in lines(c.message) {
                if strings::has_prefix(line, "Change-Id: ") {
                    c.change_id = line["Change-Id: ".length()..]
                }
            }
            b.pending_field = b.pending_field.appending(c)
            b.branchpoint_field = c.parent
            i_1 += NUM_FIELD
        }
    }
    b.commits_ahead = b.pending_field.length()
}

// CommitsBehind reports the number of commits present upstream
// that are not present in the current branch.
export function (mutable b: &Branch).commits_behind() -> integer {
    return lines(cmd_output("git", "log", "--format=format:x", (b.full_name() + "..") + b.origin_branch(), "--")).length()
}

// Submitted reports whether some form of b's pending commit
// has been cherry picked to origin.
export function (mutable b: &Branch).submitted(mutable id: string) -> boolean {
    if id == "" {
        return false
    }
    let mutable line = "Change-Id: " + id
    let mutable out = cmd_output("git", "log", "-n", "1", "-F", "--grep", line, (b.name + "..") + b.origin_branch(), "--")
    return strings::contains(out, line)
}

let staged_re = regexp::must_compile("^[ACDMR]  ")

// HasStagedChanges reports whether the working directory contains staged changes.
export function has_staged_changes() -> boolean {
    for s in non_blank_lines(cmd_output("git", "status", "-b", "--porcelain")) {
        if staged_re.match_string(s) {
            return true
        }
    }
    return false
}

let unstaged_re = regexp::must_compile("^.[ACDMR]")

// HasUnstagedChanges reports whether the working directory contains unstaged changes.
export function has_unstaged_changes() -> boolean {
    for s in non_blank_lines(cmd_output("git", "status", "-b", "--porcelain")) {
        if unstaged_re.match_string(s) {
            return true
        }
    }
    return false
}

// LocalChanges returns a list of files containing staged, unstaged, and untracked changes.
// The elements of the returned slices are typically file names, always relative to the root,
// but there are a few alternate forms. First, for renaming or copying, the element takes
// the form `from -> to`. Second, in the case of files with names that contain unusual characters,
// the files (or the from, to fields of a rename or copy) are quoted C strings.
// For now, we expect the caller only shows these to the user, so these exceptions are okay.
export function local_changes() -> ([string], [string], [string]) {
    let mutable staged: [string] = nil
    let mutable unstaged: [string] = nil
    let mutable untracked: [string] = nil
    for s in lines(cmd_output("git", "status", "-b", "--porcelain")) {
        if (s.length() < 4) or (s[2] != ' ') {
            continue
        }
        when s[0] is {
            'A' | 'C' | 'D' | 'M' | 'R' => {
                staged = staged.appending(s[3..])
            }
            '?' => {
                untracked = untracked.appending(s[3..])
            }
        }
        when s[1] is {
            'A' | 'C' | 'D' | 'M' | 'R' => {
                unstaged = unstaged.appending(s[3..])
            }
        }
    }
    return (staged, unstaged, untracked)
}

// LocalBranches returns a list of all known local branches.
// If the current directory is in detached HEAD mode, one returned
// branch will have Name == "HEAD" and DetachedHead() == true.
export function local_branches() -> [&Branch] {
    let mutable branches: [&Branch] = nil
    let mutable current = current_branch()
    for s in non_blank_lines(cmd_output("git", "branch", "-q")) {
        s = strings::trim_space(s)
        if strings::has_prefix(s, "* ") {
            s = current.name
        }
        s = strings::trim_prefix(s, "+ ")
        branches = branches.appending(&Branch { name: s })
    }
    return branches
}

export function origin_branches() -> [string] {
    let mutable branches: [string] = nil
    for line in non_blank_lines(cmd_output("git", "branch", "-a", "-q")) {
        line = strings::trim_space(line)
        {
            let mutable i = strings::index(line, " -> ")
            if i >= 0 {
                line = line[..<i]
            }
        }
        let mutable name = strings::trim_space(strings::trim_prefix(line, "* "))
        if strings::has_prefix(name, "remotes/origin/") {
            branches = branches.appending(strings::trim_prefix(name, "remotes/"))
        }
    }
    return branches
}

// GerritChange returns the change metadata from the Gerrit server
// for the branch's pending change.
// The extra strings are passed to the Gerrit API request as o= parameters,
// to enable additional information. Typical values include "LABELS" and "CURRENT_REVISION".
// See https://gerrit-review.googlesource.com/Documentation/rest-api-changes.html for details.
export function (mutable b: &Branch).gerrit_change(mutable c: &Commit, mutable extra: [string]...) -> (&GerritChange, Error) {
    if not b.has_pending_commit() {
        return (nil, fmt::errorf("no changes pending"))
    }
    if c.change_id == "" {
        return (nil, fmt::errorf("missing Change-Id"))
    }
    let mutable id = full_change_id(b, c)
    for (i, x) in extra {
        if i == 0 {
            id += "?"
        } else {
            id += "&"
        }
        id += "o=" + x
    }
    return read_gerrit_change(id)
}

// GerritChanges returns the change metadata from the Gerrit server
// for the given changes, which each be the result of fullChangeID(b, c) for some c.
// The extra strings are passed to the Gerrit API request as o= parameters,
// to enable additional information. Typical values include "LABELS" and "CURRENT_REVISION".
// See https://gerrit-review.googlesource.com/Documentation/rest-api-changes.html for details.
export function (mutable b: &Branch).gerrit_changes(mutable ids: [string], mutable extra: [string]...) -> ([[&GerritChange]], Error) {
    let mutable q = ""
    for id in ids {
        if q != "" {
            q += "&"
        }
        if strings::has_suffix(id, "~") {
            q += "q=is:closed+is:open"
            continue
        }
        q += "q=change:" + url::query_escape(id)
    }
    if q == "" {
        return (nil, fmt::errorf("no changes found"))
    }
    for x in extra {
        q += "&o=" + url::query_escape(x)
    }
    return read_gerrit_changes(q)
}

// CommitByRev finds a unique pending commit by its git <rev>.
// It dies if rev cannot be resolved to a commit or that commit is not
// pending on b using the action ("mail", "submit") in the failure message.
export function (mutable b: &Branch).commit_by_rev(mutable action: string, mutable rev: string) -> &Commit {
    let (mutable hash, mutable err) = cmd_output_err("git", "rev-parse", "--verify", rev + "^{commit}")
    if err != nil {
        let mutable msg = strings::trim_prefix(trim(err.error()), "fatal: ")
        dief("cannot %s: %s", action, msg)
    }
    hash = trim(hash)
    let mutable c: &Commit = nil
    for c1 in b.pending() {
        if c1.hash == hash {
            c = c1
            break
        }
    }
    if c == nil {
        dief("cannot %s: commit hash %q not found in the current branch", action, hash)
    }
    return c
}

// DefaultCommit returns the default pending commit for this branch.
// It dies if there is not exactly one pending commit,
// using the action (e.g. "mail", "submit") and optional extra instructions
// in the failure message.
export function (mutable b: &Branch).default_commit(mutable action: string, mutable extra: string) -> &Commit {
    let mutable work = b.pending()
    if work.length() == 0 {
        dief("cannot %s: no changes pending", action)
    }
    if work.length() >= 2 {
        let mutable buf: bytes::Buffer = bytes::Buffer {}
        for c in work {
            fmt::fprintf(&buf, "\n\t%s %s", c.short_hash, c.subject)
        }
        if extra != "" {
            extra = "; " + extra
        }
        dief("cannot %s: multiple changes pending%s:%s", action, extra, buf.string())
    }
    return work[0]
}

// ListFiles returns the list of files in a given commit.
export function list_files(mutable c: &Commit) -> [string] {
    if c.parent == "" {
        return nil
    }
    return non_blank_lines(cmd_output("git", "diff", "--name-only", c.parent, c.hash, "--"))
}

function cmd_branchpoint(mutable args: [string]) {
    expect_zero_args(args, "branchpoint")
    let mutable b = current_branch()
    b.need_origin_branch("branchpoint")
    fmt::fprintf(stdout(), "%s\n", b.branchpoint())
}

function cmd_rebase_work(mutable args: [string]) {
    expect_zero_args(args, "rebase-work")
    let mutable b = current_branch()
    if has_staged_changes() or has_unstaged_changes() {
        dief("cannot rebase with uncommitted work")
    }
    if b.pending().length() == 0 {
        dief("no pending work")
    }
    run("git", "rebase", "-i", b.branchpoint())
}
