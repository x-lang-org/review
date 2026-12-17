// Copyright 2014 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import fmt
import os
import strings
import testing

const GOOD_GO = "package good\n"
const BAD_GO = " package bad1 "
const BAD_GO_FIXED = "package bad1\n"
const BAD2_GO = " package bad2 "
const BAD2_GO_FIXED = "package bad2\n"
const BROKEN_GO = "package B R O K E N"

export function test_gofmt(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    {
        let mutable err = os::mkdir_all(gt.client + "/test/bench", 0755)
        if err != nil {
            t.fatal(err)
        }
    }
    {
        let mutable err_1 = os::mkdir_all(gt.client + "/vendor", 0755)
        if err_1 != nil {
            t.fatal(err_1)
        }
    }
    write(t, gt.client + "/bad.go", BAD_GO, 0644)
    write(t, gt.client + "/good.go", GOOD_GO, 0644)
    write(t, gt.client + "/vendor/bad.go", BAD_GO, 0644)
    write(t, gt.client + "/test/bad.go", BAD_GO, 0644)
    write(t, gt.client + "/test/good.go", GOOD_GO, 0644)
    write(t, gt.client + "/test/bench/bad.go", BAD_GO, 0644)
    write(t, gt.client + "/test/bench/good.go", GOOD_GO, 0644)
    trun(t, gt.client, "git", "add", ".")
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, "bad.go\n", "!good.go", from_slash("!test/bad"), from_slash("test/bench/bad.go"), from_slash("!vendor/bad.go"))
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, "bad.go\n", "!good.go", from_slash("!test/bad"), from_slash("test/bench/bad.go"), from_slash("!vendor/bad.go"))
    test_main(t, "gofmt")
    test_no_stdout(t)
    test_main(t, "gofmt", "-l")
    test_no_stdout(t)
    write(t, gt.client + "/bad.go", BAD_GO, 0644)
    write(t, gt.client + "/broken.go", BROKEN_GO, 0644)
    trun(t, gt.client, "git", "add", ".")
    test_main_died(t, "gofmt", "-l")
    test_printed_stdout(t, "bad.go")
    test_printed_stderr(t, "gofmt reported errors", "broken.go")
}

export function test_gofmt_subdir(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    mkdir(t, gt.client + "/dir1")
    mkdir(t, gt.client + "/longnamedir2")
    write(t, gt.client + "/dir1/bad1.go", BAD_GO, 0644)
    write(t, gt.client + "/longnamedir2/bad2.go", BAD_GO, 0644)
    trun(t, gt.client, "git", "add", ".")
    chdir(t, gt.client)
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, from_slash("dir1/bad1.go"), from_slash("longnamedir2/bad2.go"))
    chdir(t, gt.client + "/dir1")
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, "bad1.go", from_slash("!/bad1.go"), from_slash("longnamedir2/bad2.go"))
    chdir(t, gt.client + "/longnamedir2")
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, "bad2.go", from_slash("!/bad2.go"), from_slash("dir1/bad1.go"))
    mkdir(t, gt.client + "/z")
    chdir(t, gt.client + "/z")
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, from_slash("longnamedir2/bad2.go"), from_slash("dir1/bad1.go"))
}

export function test_gofmt_subdir_index_checkout(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    mkdir(t, gt.client + "/dir1")
    mkdir(t, gt.client + "/longnamedir2")
    write(t, gt.client + "/dir1/bad1.go", BAD_GO, 0644)
    write(t, gt.client + "/longnamedir2/bad2.go", BAD_GO, 0644)
    trun(t, gt.client, "git", "add", ".")
    write(t, gt.client + "/dir1/bad1.go", GOOD_GO, 0644)
    write(t, gt.client + "/longnamedir2/bad2.go", GOOD_GO, 0644)
    chdir(t, gt.client)
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, from_slash("dir1/bad1.go (staged)"), from_slash("longnamedir2/bad2.go (staged)"))
    chdir(t, gt.client + "/dir1")
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, "bad1.go (staged)", from_slash("!/bad1.go"), from_slash("longnamedir2/bad2.go (staged)"))
    chdir(t, gt.client + "/longnamedir2")
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, "bad2.go (staged)", from_slash("!/bad2.go"), from_slash("dir1/bad1.go (staged)"))
    mkdir(t, gt.client + "/z")
    chdir(t, gt.client + "/z")
    test_main(t, "gofmt", "-l")
    test_printed_stdout(t, from_slash("longnamedir2/bad2.go (staged)"), from_slash("dir1/bad1.go (staged)"))
}

export function test_gofmt_unstaged(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    gt.work(t)
    let mutable name = ([string]) { "good", "bad", "bad2", "broken" }
    let mutable orig = ([string]) { GOOD_GO, BAD_GO, BAD2_GO, BROKEN_GO }
    let mutable fixed = ([string]) { GOOD_GO, BAD_GO_FIXED, BAD2_GO_FIXED, BROKEN_GO }
    const N = 4
    let mutable all_files: [string] = nil
    let mutable want_out: [string] = nil
    let mutable want_err: [string] = nil
    let mutable write_files = function(mutable n: integer) {
        all_files = nil
        want_out = nil
        want_err = nil
        {
            let mutable i = 0
            while i < ((N * N) * N) {
                let mutable j = i
                {
                    let mutable k = 0
                    while k < ((3 - 1) - n) {
                        j /= N
                        k += 1
                    }
                }
                let mutable text = orig[j % N]
                let mutable file = fmt::sprintf("%s-%s-%s.go", name[(i / N) / N], name[(i / N) % N], name[i % N])
                all_files = all_files.appending(file)
                write(t, (gt.client + "/") + file, text, 0644)
                if ((i / N) % N) != (i % N) {
                    let mutable staged = file + " (staged)"
                    when {
                        strings::contains(file, "-bad-") | strings::contains(file, "-bad2-") => {
                            want_out = want_out.appending(staged)
                            want_err = want_err.appending("!" + staged)
                        }
                        strings::contains(file, "-broken-") => {
                            want_out = want_out.appending("!" + staged)
                            want_err = want_err.appending(staged)
                        }
                        _ => {
                            want_out = want_out.appending("!" + staged)
                            want_err = want_err.appending("!" + staged)
                        }
                    }
                }
                when {
                    strings::contains(file, "-bad.go") | strings::contains(file, "-bad2.go") => {
                        if ((i / N) % N) != (i % N) {
                            file += " (unstaged)"
                        }
                        want_out = want_out.appending(file + "\n")
                        want_err = want_err.appending(("!" + file) + ":").appending(("!" + file) + " (unstaged)")
                    }
                    strings::contains(file, "-broken.go") => {
                        want_out = want_out.appending(("!" + file) + "\n").appending(("!" + file) + " (unstaged)")
                        want_err = want_err.appending(file + ":")
                    }
                    _ => {
                        want_out = want_out.appending(("!" + file) + "\n").appending(("!" + file) + ":").appending(("!" + file) + " (unstaged)")
                        want_err = want_err.appending(("!" + file) + "\n").appending(("!" + file) + ":").appending(("!" + file) + " (unstaged)")
                    }
                }
                i += 1
            }
        }
    }
    write_files(0)
    trun(t, gt.client, "git", "add", ".")
    trun(t, gt.client, "git", "commit", "-m", "msg")
    write_files(1)
    trun(t, gt.client, "git", "add", ".")
    write_files(2)
    test_main_died(t, "gofmt", "-l")
    test_printed_stdout(t, want_out...)
    test_printed_stderr(t, want_err...)
    test_main_died(t, "gofmt", "-l")
    test_printed_stdout(t, want_out...)
    test_printed_stderr(t, want_err...)
    test_main_died(t, "gofmt")
    test_no_stdout(t)
    test_printed_stderr(t, want_err...)
    for (i_1, file_1) in all_files {
        {
            let (mutable data, mutable err) = os::read_file((gt.client + "/") + file_1)
            if err != nil {
                t.errorf("%v", err)
            } else {
                {
                    let mutable want = fixed[i_1 % N]
                    if (data as string) != want {
                        t.errorf("%s: working tree = %q, want %q", file_1, (data as string), want)
                    }
                }
            }
        }
        {
            let (mutable data_1, mutable want_1) = (trun(t, gt.client, "git", "show", ":" + file_1), fixed[(i_1 / N) % N])
            if data_1 != want_1 {
                t.errorf("%s: index = %q, want %q", file_1, data_1, want_1)
            }
        }
        {
            let (mutable data_2, mutable want_2) = (trun(t, gt.client, "git", "show", "HEAD:" + file_1), orig[(i_1 / N) / N])
            if data_2 != want_2 {
                t.errorf("%s: commit = %q, want %q", file_1, data_2, want_2)
            }
        }
    }
    test_main_died(t, "gofmt", "-l")
    test_no_stdout(t)
    test_printed_stderr(t, want_err...)
}

export function test_gofmt_ambiguous_revision(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    t.logf("creating file that conflicts with revision parameter")
    write(t, gt.client + "/HEAD", "foo", 0644)
    test_main(t, "gofmt")
}

export function test_gofmt_fast_forward_merge(mutable t: &testing::T) {
    let mutable gt = new_git_test(t)
    defer gt.done()
    write(t, gt.server + "/file", "more work", 0644)
    trun(t, gt.server, "git", "commit", "-m", "work", "file")
    trun(t, gt.server, "git", "merge", "-m", "merge", "dev.branch")
    write(t, gt.server + "/bad.go", "package {\n", 0644)
    trun(t, gt.server, "git", "add", "bad.go")
    trun(t, gt.server, "git", "commit", "-m", "bad go")
    trun(t, gt.client, "git", "checkout", "main")
    trun(t, gt.client, "git", "pull")
    test_main(t, "change", "dev.branch")
    trun(t, gt.client, "git", "pull")
    trun(t, gt.client, "git", "merge", "--ff-only", "main")
    let mutable main_hash = strings::trim_space(trun(t, gt.server, "git", "rev-parse", "main"))
    let mutable dev_hash = strings::trim_space(trun(t, gt.client, "git", "rev-parse", "HEAD"))
    if main_hash != dev_hash {
        t.logf("branches:\n%s", trun(t, gt.client, "git", "branch", "-a", "-v"))
        t.logf("log:\n%s", trun(t, gt.client, "git", "log", "--graph", "--decorate"))
        t.fatalf("setup wrong - got different commit hashes on main and dev branch")
    }
    test_main(t, "gofmt")
    test_no_stdout(t)
    test_no_stderr(t)
}
