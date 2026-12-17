// Copyright 2015 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.

module main

import fmt
import net.url
import os
import path.filepath
import strings

let mutable config_path: string
let mutable cached_config: {string: string}

// Config returns the code review config.
// Configs consist of lines of the form "key: value".
// Lines beginning with # are comments.
// If there is no config, it returns an empty map.
// If the config is malformed, it dies.
function config() -> {string: string} {
    if cached_config != nil {
        return cached_config
    }
    config_path = filepath::join(repo_root(), "codereview.cfg")
    let (mutable b, mutable err) = os::read_file(config_path)
    let mutable raw = (b as string)
    if err != nil {
        verbosef("%sfailed to load config from %q: %v", raw, config_path, err)
        cached_config = ({string: string})::new()
        return cached_config
    }
    (cached_config, err) = parse_config(raw)
    if err != nil {
        dief("%v", err)
    }
    return cached_config
}

// haveGerrit returns true if gerrit should be used.
// To enable gerrit, codereview.cfg must be present with "gerrit" property set to
// the gerrit https URL or the git origin must be to
// "https://<project>.googlesource.com/<repo>".
function have_gerrit() -> boolean {
    let mutable gerrit = config()["gerrit"]
    let mutable origin = trim(cmd_output("git", "config", "remote.origin.url"))
    return have_gerrit_internal(gerrit, origin)
}

// haveGerritInternal is the same as haveGerrit but factored out
// for testing.
function have_gerrit_internal(mutable gerrit: string, mutable origin: string) -> boolean {
    if gerrit == "off" {
        return false
    }
    if gerrit != "" {
        return true
    }
    let (mutable u, mutable err) = url::parse(origin)
    if err != nil {
        return false
    }
    if (u.scheme == "sso") or (u.scheme == "rpc") {
        return true
    }
    if u.scheme != "https" {
        return false
    }
    return strings::has_suffix(u.host, ".googlesource.com")
}

function have_git_hub() -> boolean {
    let mutable origin = trim(cmd_output("git", "config", "remote.origin.url"))
    return strings::contains(origin, "github.com")
}

function parse_config(mutable raw: string) -> ({string: string}, Error) {
    let mutable cfg = ({string: string})::new()
    for line in non_blank_lines(raw) {
        line = strings::trim_space(line)
        if strings::has_prefix(line, "#") {
            continue
        }
        let mutable fields = strings::split_n(line, ":", 2)
        if fields.length() != 2 {
            return (nil, fmt::errorf("bad config line, expected 'key: value': %q", line))
        }
        cfg[strings::trim_space(fields[0])] = strings::trim_space(fields[1])
    }
    return (cfg, nil)
}
