// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import bytes
import fmt
import io
import net.http
import slices
import sort
import strings
import time

let mutable pending_local: boolean
let mutable pending_current_only: boolean
let mutable pending_short: boolean
let mutable pending_gerrit: boolean

// A pendingBranch collects information about a single pending branch.
// We overlap the reading of this information for each branch.
struct PendingBranch {
    export &Branch,
    current: boolean,
    staged: [string],
    unstaged: [string],
    untracked: [string],
}

// load populates b with information about the branch.
function (mutable b: &PendingBranch).load() {
    b.load_pending()
    if not b.current and (b.commits_ahead == 0) {
        return
    }
    b.origin_branch()
    if b.current {
        (b.staged, b.unstaged, b.untracked) = local_changes()
    }
    let mutable changei_ds: [string] = nil
    let mutable commits: [&Commit] = nil
    for c in b.pending() {
        c.committed = list_files(c)
        if c.change_id == "" {
            c.gerr = fmt::errorf("missing Change-Id in commit message")
        } else {
            changei_ds = changei_ds.appending(full_change_id(b.Branch, c))
            commits = commits.appending(c)
        }
    }
    if not pending_local {
        let (mutable gs, mutable err) = b.gerrit_changes(changei_ds, "DETAILED_LABELS", "CURRENT_REVISION", "MESSAGES", "DETAILED_ACCOUNTS")
        if (gs.length() != commits.length()) and (err == nil) {
            err = fmt::errorf("invalid response from Gerrit server - %d queries but %d results", changei_ds.length(), gs.length())
        }
        if err != nil {
            for c_1 in commits {
                if c_1.gerr != nil {
                    c_1.gerr = err
                }
            }
        } else {
            for (i, c_2) in commits {
                if gs[i].length() == 1 {
                    c_2.g = gs[i][0]
                }
            }
        }
    }
    for c_3 in b.pending() {
        if c_3.g == nil {
            c_3.g = &GerritChange {}
        }
    }
}

function cmd_pending(mutable args: [string]) {
    flags.bool_var(&pending_current_only, "c", false, "show only current branch")
    flags.bool_var(&pending_local, "l", false, "use only local information - no network operations")
    flags.bool_var(&pending_short, "s", false, "show short listing (may not be used with -g)")
    flags.bool_var(&pending_gerrit, "g", false, "show a different Gerrit-based listing (may not be used with -s)")
    flags.parse(args)
    if flags.args().length() > 0 {
        fmt::fprintf(stderr(), "Usage: %s pending %s [-c] [-g] [-l] [-s]\n", PROG_NAME, GLOBAL_FLAGS)
        exit(2)
    }
    if pending_short and pending_gerrit {
        fmt::fprintf(stderr(), "%s: using -g and -s together is not supported\n", PROG_NAME)
        exit(2)
    }
    let mutable done_fetch = Channel<boolean>::new(1)
    if pending_local {
        done_fetch.send(true)
    } else {
        http::default_client.timeout = 60 * time::SECOND
        concurrently { function() {
                run("git", "fetch", "-q")
                done_fetch.send(true)
            }() }
    }
    let mutable branches: [&PendingBranch] = nil
    branches = ([&PendingBranch]) { &PendingBranch { Branch: current_branch(), current: true } }
    if not pending_current_only {
        let mutable current = current_branch().name
        for b in local_branches() {
            if b.name != current {
                branches = branches.appending(&PendingBranch { Branch: b })
            }
        }
    }
    let mutable work = Channel<&PendingBranch>::new(branches.length())
    let mutable done = Channel<boolean>::new(branches.length())
    for b_1 in branches {
        work.send(b_1)
    }
    close(work)
    let mutable n = branches.length()
    if n > 10 {
        n = 10
    }
    {
        let mutable i = 0
        while i < n {
            concurrently { function() {
                    for b_2 in work {
                        b_2.load()
                        done.send(true)
                    }
                }() }
            i += 1
        }
    }
    for _ in branches {
        done.receive()
    }
    done_fetch.receive()
    if not pending_gerrit {
        print_pending_standard(branches)
    } else {
        print_pending_gerrit(branches)
    }
}

// printPendingStandard prints the default output format,
// as modified by pendingShort.
function print_pending_standard(mutable branches: [&PendingBranch]) {
    let mutable buf: bytes::Buffer = bytes::Buffer {}
    let mutable print_file_list = function(mutable name: string, mutable list: [string]) {
        if list.length() == 0 {
            return
        }
        fmt::fprintf(&buf, "\tFiles %s:\n", name)
        for file in list {
            fmt::fprintf(&buf, "\t\t%s\n", file)
        }
    }
    for b in branches {
        if not b.current and (b.commits_ahead == 0) {
            continue
        }
        fmt::fprintf(&buf, "%s", b.name)
        let mutable work = b.pending()
        if work.length() > 0 {
            fmt::fprintf(&buf, " %.7s..%s", b.branchpoint_field, work[0].short_hash)
        }
        let mutable tags: [string] = nil
        if b.detached_head() {
            tags = tags.appending("detached")
        } else if b.current {
            tags = tags.appending("current branch")
        }
        if all_mailed(work) and (work.length() > 0) {
            tags = tags.appending("all mailed")
        }
        if all_submitted(work) and (work.length() > 0) {
            tags = tags.appending("all submitted")
        }
        {
            let mutable n = b.commits_behind()
            if n > 0 {
                tags = tags.appending(fmt::sprintf("%d behind", n))
            }
        }
        {
            let mutable br = b.origin_branch()
            if br == "" {
                tags = tags.appending("remote branch unknown")
            } else if (br != "origin/master") and (br != "origin/main") {
                tags = tags.appending("tracking " + strings::trim_prefix(b.origin_branch(), "origin/"))
            }
        }
        if tags.length() > 0 {
            fmt::fprintf(&buf, " (%s)", strings::join(tags, ", "))
        }
        fmt::fprintf(&buf, "\n")
        let mutable printed = false
        if b.current and (((b.staged.length() + b.unstaged.length()) + b.untracked.length()) > 0) {
            printed = true
            fmt::fprintf(&buf, "+ uncommitted changes\n")
            print_file_list("untracked", b.untracked)
            print_file_list("unstaged", b.unstaged)
            print_file_list("staged", b.staged)
            if not pending_short {
                fmt::fprintf(&buf, "\n")
            }
        }
        for c in work {
            printed = true
            fmt::fprintf(&buf, "+ ")
            format_commit(&buf, c, pending_short)
            if not pending_short {
                print_file_list("in this change", c.committed)
                fmt::fprintf(&buf, "\n")
            }
        }
        if pending_short or not printed {
            fmt::fprintf(&buf, "\n")
        }
    }
    stdout().write(buf.bytes())
}

// formatCommit writes detailed information about c to w. c.g must
// have the "CURRENT_REVISION" (or "ALL_REVISIONS") and
// "DETAILED_LABELS" options set.
//
// If short is true, this writes a single line overview.
//
// If short is false, this writes detailed information about the
// commit and its Gerrit state.
function format_commit(mutable w: io::Writer, mutable c: &Commit, mutable short: boolean) {
    let mutable g = c.g
    if g == nil {
        g = &GerritChange {}
    }
    let mutable msg = strings::trim_right(c.message, "\r\n")
    fmt::fprintf(w, "%s", c.short_hash)
    let mutable tags: [string] = nil
    if short {
        {
            let mutable i = strings::index(msg, "\n")
            if i >= 0 {
                msg = msg[..<i]
            }
        }
        fmt::fprintf(w, " %s", msg)
        if g.number != 0 {
            tags = tags.appending(fmt::sprintf("CL %d%s", g.number, code_review_scores(g)))
        }
    } else {
        if g.number != 0 {
            fmt::fprintf(w, " %s/%d", auth.url, g.number)
        }
    }
    if g.current_revision == c.hash {
        tags = tags.appending("mailed")
    }
    when g.status is {
        "MERGED" => {
            tags = tags.appending("submitted")
        }
        "ABANDONED" => {
            tags = tags.appending("abandoned")
        }
    }
    if c.parents.length() > 1 {
        let mutable h: [string] = nil
        for p in c.parents[1..] {
            h = h.appending(p[..<7])
        }
        tags = tags.appending("merge=" + strings::join(h, ","))
    }
    if g.unresolved_comment_count > 0 {
        tags = tags.appending(fmt::sprintf("%d unresolved comments", g.unresolved_comment_count))
    }
    if tags.length() > 0 {
        fmt::fprintf(w, " (%s)", strings::join(tags, ", "))
    }
    fmt::fprintf(w, "\n")
    if short {
        return
    }
    fmt::fprintf(w, "\t%s\n", strings::replace(msg, "\n", "\n\t", -1))
    fmt::fprintf(w, "\n")
    for name in g.label_names() {
        let mutable label_ = g.labels[name]
        let mutable min_value = 10000
        let mutable max_value = -10000
        let mutable by_score = ({integer: [string]})::new()
        for x in label_.all {
            if ((g.owner != nil) and (x.id == g.owner.id)) and (x.value == 0) {
                continue
            }
            by_score[x.value] = by_score[x.value].appending(x.name)
            if min_value > x.value {
                min_value = x.value
            }
            if max_value < x.value {
                max_value = x.value
            }
        }
        if ((min_value >= 0) and (max_value <= 0)) and (name != "Code-Review") {
            continue
        }
        fmt::fprintf(w, "\t%s:\n", name)
        {
            let mutable score = max_value
            while score >= min_value {
                let mutable who = by_score[score]
                if (who.length() == 0) or ((score == 0) and (name != "Code-Review")) {
                    score -= 1
                    continue
                }
                sort::strings(who)
                fmt::fprintf(w, "\t\t%+d %s\n", score, strings::join(who, ", "))
                score -= 1
            }
        }
    }
}

// codeReviewScores reports the code review scores as tags for the short output.
//
// g must have the "DETAILED_LABELS" option set.
function code_review_scores(mutable g: &GerritChange) -> string {
    let mutable label_ = g.labels["Code-Review"]
    if label_ == nil {
        return ""
    }
    let mutable min_value = 10000
    let mutable max_value = -10000
    for x in label_.all {
        if min_value > x.value {
            min_value = x.value
        }
        if max_value < x.value {
            max_value = x.value
        }
    }
    let mutable scores: string = ""
    if min_value < 0 {
        scores += fmt::sprintf(" %d", min_value)
    }
    if max_value > 0 {
        scores += fmt::sprintf(" %+d", max_value)
    }
    return scores
}

// printPendingGerrit prints the Gerrit-based format.
// This prints only CLs that have been fully sent to Gerrit,
// with their CL number and the topic line.
function print_pending_gerrit(mutable branches: [&PendingBranch]) {
    struct BranchBuf {
        name: string,
        buf: bytes::Buffer,
        updated: time::Time,
    }
    let mutable branch_bufs: [&BranchBuf] = nil
    for b in branches {
        if b.commits_ahead == 0 {
            continue
        }
        let mutable work = b.pending()
        if work.length() == 0 {
            continue
        }
        let mutable updated_str: string = ""
        for c in work {
            if c.g.updated != "" {
                updated_str = c.g.updated
                break
            }
            if c.g.created != "" {
                updated_str = c.g.created
                break
            }
        }
        let mutable updated: time::Time = time::Time {}
        if updated_str != "" {
            let mutable err: Error = nil
            (updated, err) = time::parse("2006-01-02 15:04:05.999999999", updated_str)
            if err != nil {
                fmt::fprintf(stderr(), "failed to parse gerrit timestamp %q: %v\n", updated_str, err)
            }
        }
        let mutable bb = &BranchBuf { name: b.name, updated: updated }
        branch_bufs = branch_bufs.appending(bb)
        if all_submitted(work) {
            fmt::fprintf(&bb.buf, "- branch %s submitted\n", b.name)
            continue
        }
        if all_abandoned(work) {
            fmt::fprintf(&bb.buf, "- branch %s abandoned\n", b.name)
            continue
        }
        fmt::fprintf(&bb.buf, "- branch %s updated %s\n", b.name, updated)
        for c_1 in work {
            if c_1.g.number == 0 {
                continue
            }
            fmt::fprintf(&bb.buf, "  https://go.dev/cl/%d %s\n", c_1.g.number, c_1.g.subject)
        }
    }
    slices::sort_func(branch_bufs, function(mutable a: &BranchBuf, mutable b_1: &BranchBuf) -> integer {
        {
            let mutable r = a.updated.compare(b_1.updated)
            if r != 0 {
                return r
            }
        }
        return strings::compare(a.name, b_1.name)
    })
    for bb_1 in branch_bufs {
        stdout().write(bb_1.buf.bytes())
    }
}

// allMailed reports whether all commits in work have been posted to Gerrit.
function all_mailed(mutable work: [&Commit]) -> boolean {
    for c in work {
        if c.hash != c.g.current_revision {
            return false
        }
    }
    return true
}

// allSubmitted reports whether all commits in work have been submitted to the origin branch.
function all_submitted(mutable work: [&Commit]) -> boolean {
    for c in work {
        if c.g.status != "MERGED" {
            return false
        }
    }
    return true
}

// allAbandoned reports whether all commits in work have been abandoned.
function all_abandoned(mutable work: [&Commit]) -> boolean {
    for c in work {
        if c.g.status != "ABANDONED" {
            return false
        }
    }
    return true
}

// suffix returns an empty string if n == 1, s otherwise.
function suffix(mutable n: integer, mutable s: string) -> string {
    if n == 1 {
        return ""
    }
    return s
}
