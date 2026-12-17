// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import fmt
import os
import regexp
import sort
import strings
import unicode
import unicode.utf8

function cmd_mail(mutable args: [string]) {
    let mutable r_list = new(StringList)
    let mutable cc_list = new(StringList)
    let mutable diff_1 = flags.bool("diff", false, "show change commit diff and don't upload or mail")
    let mutable force = flags.bool("f", false, "mail even if there are staged changes")
    let mutable hashtag_list = new(StringList)
    let mutable no_key_check = flags.bool("nokeycheck", false, "set 'git push -o nokeycheck', to prevent Gerrit from checking for private keys")
    let mutable ready = flags.bool("ready", false, "set the status of a change to ready for review")
    let mutable topic = flags.string("topic", "", "set Gerrit topic")
    let mutable trybot = flags.bool("trybot", false, "run trybots on the uploaded CLs")
    let mutable wip = flags.bool("wip", false, "set the status of a change to Work-in-Progress")
    let mutable noverify = flags.bool("no-verify", false, "disable presubmits")
    let mutable auto_submit = flags.bool("autosubmit", false, "set autosubmit on the uploaded CLs")
    flags.var(r_list, "r", "comma-separated list of reviewers")
    flags.var(cc_list, "cc", "comma-separated list of people to CC:")
    flags.var(hashtag_list, "hashtag", "comma-separated list of tags to set")
    flags.usage = function() {
        fmt::fprintf(stderr(), (("Usage: %s mail %s [-r reviewer,...] [-cc mail,...]\n" + "\t[-autosubmit] [-f] [-diff] [-hashtag tag,...]\n") + "\t[-nokeycheck] [-ready] [-topic topic] [-trybot]\n") + "\t[-wip] [commit]\n", PROG_NAME, GLOBAL_FLAGS)
        exit(2)
    }
    flags.parse(args)
    if flags.args().length() > 1 {
        flags.usage()
        exit(2)
    }
    if *ready and *wip {
        fmt::fprintln(stderr(), "-ready and -wip flags are mutually exclusive; must use at most one at a time")
        exit(2)
    }
    let mutable trybot_votes: [string] = nil
    when os::getenv("GIT_CODEREVIEW_TRYBOT") is {
        "" | "luci" => {
            trybot_votes = ([string]) { "Commit-Queue+1" }
        }
        "farmer" => {
            trybot_votes = ([string]) { "Run-TryBot" }
        }
        "both" => {
            trybot_votes = ([string]) { "Commit-Queue+1", "Run-TryBot" }
        }
        _ => {
            fmt::fprintln(stderr(), "GIT_CODEREVIEW_TRYBOT must be unset, blank, or one of 'luci', 'farmer', or 'both'")
            exit(2)
        }
    }
    let mutable b = current_branch()
    let mutable c: &Commit = nil
    if flags.args().length() == 1 {
        c = b.commit_by_rev("mail", flags.arg(0))
    } else {
        c = b.default_commit("mail", "must specify commit on command line; use HEAD to mail all pending changes")
    }
    if *diff_1 {
        run("git", "diff", (b.branchpoint()[..<7] + "..") + c.short_hash, "--")
        return
    }
    if (list_files(c).length() == 0) and (c.parents.length() == 1) {
        dief("cannot mail: commit %s is empty", c.short_hash)
    }
    let mutable found_commit = false
    for c1 in b.pending() {
        if c1 == c {
            found_commit = true
        }
        if not found_commit {
            continue
        }
        if strings::contains(strings::to_lower(c1.message), "do not mail") {
            dief("%s: CL says DO NOT MAIL", c1.short_hash)
        }
        if strings::has_prefix(c1.message, "fixup!") {
            dief("%s: CL is a fixup! commit", c1.short_hash)
        }
        if strings::has_prefix(c1.message, "squash!") {
            dief("%s: CL is a squash! commit", c1.short_hash)
        }
        for f in list_files(c1) {
            if (strings::has_prefix(f, ".#") or strings::has_suffix(f, "~")) or (strings::has_prefix(f, "#") and strings::has_suffix(f, "#")) {
                dief("cannot mail temporary files: %s", f)
            }
        }
    }
    if not found_commit {
        dief("internal error: did not find chosen commit on current branch")
    }
    if not *force and has_staged_changes() {
        dief("there are staged changes; aborting.\n" + "Use '%s change' to include them or '%s mail -f' to force it.", PROG_NAME, PROG_NAME)
    }
    if not utf8::valid_string(c.message) {
        dief("cannot mail message with invalid UTF-8")
    }
    for r in c.message {
        if not unicode::is_print(r) and not unicode::is_space(r) {
            dief("cannot mail message with non-printable rune %q", r)
        }
    }
    load_gerrit_origin()
    let mutable ref_spec = b.push_spec(c)
    let mutable start = "%"
    if *r_list != "" {
        ref_spec += mail_list(start, "r", ((*r_list) as string))
        start = ","
    }
    if *cc_list != "" {
        ref_spec += mail_list(start, "cc", ((*cc_list) as string))
        start = ","
    }
    if *hashtag_list != "" {
        for tag in strings::split(((*hashtag_list) as string), ",") {
            if tag == "" {
                dief("hashtag may not contain empty tags")
            }
            ref_spec += (start + "hashtag=") + tag
            start = ","
        }
    }
    if *ready {
        ref_spec += start + "ready"
        start = ","
    }
    if *topic != "" {
        if strings::contains(*topic, ",") {
            dief("topic may not contain a comma")
        }
        ref_spec += (start + "topic=") + *topic
        start = ","
    }
    if *trybot {
        for v in trybot_votes {
            ref_spec += (start + "l=") + v
            start = ","
        }
    }
    if *wip {
        ref_spec += start + "wip"
        start = ","
    }
    if *auto_submit {
        ref_spec += start + "l=Auto-Submit"
    }
    args = ([string]) { "push", "-q" }
    if *no_key_check {
        args = args.appending("-o").appending("nokeycheck")
    }
    if *noverify {
        args = args.appending("--no-verify")
    }
    args = args.appending("origin").appending(ref_spec)
    run("git", args...)
    run("git", "tag", "--no-sign", "-f", b.name + ".mailed", c.short_hash)
}

// PushSpec returns the spec for a Gerrit push command to publish the change c in b.
// If c is nil, PushSpec returns a spec for pushing all changes in b.
export function (mutable b: &Branch).push_spec(mutable c: &Commit) -> string {
    let mutable local = "HEAD"
    if (c != nil) and ((b.pending().length() == 0) or (b.pending()[0].hash != c.hash)) {
        local = c.short_hash
    }
    return (local + ":refs/for/") + strings::trim_prefix(b.origin_branch(), "origin/")
}

// mailAddressRE matches the mail addresses we admit. It's restrictive but admits
// all the addresses in the Go CONTRIBUTORS file at time of writing (tested separately).
let mail_address_re = regexp::must_compile("^([a-zA-Z0-9][-_.a-zA-Z0-9]*)(@[-_.a-zA-Z0-9]+)?$")

// mailList turns the list of mail addresses from the flag value into the format
// expected by gerrit. The start argument is a % or , depending on where we
// are in the processing sequence.
function mail_list(mutable start: string, mutable tag: string, mutable flag_list: string) -> string {
    let mutable errors = false
    let mutable spec = start
    let mutable short = ""
    let mutable long = ""
    for (i, addr) in strings::split(flag_list, ",") {
        let mutable m = mail_address_re.find_string_submatch(addr)
        if m == nil {
            printf("invalid reviewer mail address: %s", addr)
            errors = true
            continue
        }
        if m[2] == "" {
            let mutable email = mail_lookup(addr)
            if email == "" {
                printf("unknown reviewer: %s", addr)
                errors = true
                continue
            }
            short += "," + addr
            long += "," + email
            addr = email
        }
        if i > 0 {
            spec += ","
        }
        spec += (tag + "=") + addr
    }
    if short != "" {
        verbosef("expanded %s to %s", short[1..], long[1..])
    }
    if errors {
        exit(1)
    }
    return spec
}

// reviewers is the list of reviewers for the current repository,
// sorted by how many reviews each has done.
let mutable reviewers: [Reviewer]

struct Reviewer {
    addr: string,
    count: integer,
}

// mailLookup translates the short name (like adg) into a full
// email address (like adg@golang.org).
// It returns "" if no translation is found.
// The algorithm for expanding short user names is as follows:
// Look at the git commit log for the current repository,
// extracting all the email addresses in Reviewed-By lines
// and sorting by how many times each address appears.
// For each short user name, walk the list, most common
// address first, and use the first address found that has
// the short user name on the left side of the @.
function mail_lookup(mutable short: string) -> string {
    load_reviewers()
    short += "@"
    for r in reviewers {
        if strings::has_prefix(r.addr, short) and not short_opt_out[r.addr] {
            return r.addr
        }
    }
    return ""
}

// shortOptOut lists email addresses whose owners have opted out
// from consideration for purposes of expanding short user names.
let mutable short_opt_out = ({string: boolean}) { "dmitshur@google.com": true, "matloob@google.com": true }

// loadReviewers reads the reviewer list from the current git repo
// and leaves it in the global variable reviewers.
// See the comment on mailLookup for a description of how the
// list is generated and used.
function load_reviewers() {
    if reviewers != nil {
        return
    }
    let mutable count_by_addr = ({string: integer})::new()
    for line in non_blank_lines(cmd_output("git", "log", "--format=format:%B", "-n", "1000")) {
        if strings::has_prefix(line, "Reviewed-by:") {
            let mutable f = strings::fields(line)
            let mutable addr = f[f.length() - 1]
            if (strings::has_prefix(addr, "<") and strings::contains(addr, "@")) and strings::has_suffix(addr, ">") {
                count_by_addr[addr[1..<addr.length() - 1]] += 1
            }
        }
    }
    reviewers = ([Reviewer])::with_length(0)
    for (addr_1, count) in count_by_addr {
        reviewers = reviewers.appending(Reviewer { addr: addr_1, count: count })
    }
    sort::sort((reviewers as ReviewersByCount))
}

type ReviewersByCount = [Reviewer]

export function (mutable x: ReviewersByCount).len() -> integer {
    return x.length()
}

export function (mutable x: ReviewersByCount).swap(mutable i: integer, mutable j: integer) {
    (x[i], x[j]) = (x[j], x[i])
}

export function (mutable x: ReviewersByCount).less(mutable i: integer, mutable j: integer) -> boolean {
    if x[i].count != x[j].count {
        return x[i].count > x[j].count
    }
    return x[i].addr < x[j].addr
}

// stringList is a flag.Value that is like flag.String, but if repeated
// keeps appending to the old value, inserting commas as separators.
// This allows people to write -r rsc,adg (like the old hg command)
// but also -r rsc -r adg (like standard git commands).
// This does change the meaning of -r rsc -r adg (it used to mean just adg).
type StringList = string

export function (mutable x: &StringList).string() -> string {
    return ((*x) as string)
}

export function (mutable x: &StringList).set(mutable s: string) -> Error {
    if (*x != "") and (s != "") {
        *x += ","
    }
    *x += (s as StringList)
    return nil
}
