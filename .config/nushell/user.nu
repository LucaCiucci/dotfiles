use std assert

export def relative_to_home [] {
    let p = $in
    match (do --ignore-errors { $p | path relative-to $nu.home-dir }) {
        null => $p
        '' => '~'
        $relative_pwd => ([~ $relative_pwd] | path join)
    }
}

def git-browser-url [remote_url: string]: nothing -> string {
    let remote_url = $remote_url | str trim
    let rules = [
        {
            pattern: '^(?:git\+)?ssh://(?:[^@/]+@)?([^/:]+)(?::[0-9]+)?/(.+)$'
            replacement: 'https://$1/$2'
            scp: false
        }
        {
            pattern: '^git://([^/:]+)(?::[0-9]+)?/(.+)$'
            replacement: 'https://$1/$2'
            scp: false
        }
        # Git's scp-like SSH syntax is user@host:path, not the scp command.
        {
            pattern: '^(?:[^@/]+@)?([^/:]+):(.+)$'
            replacement: 'https://$1/$2'
            scp: true
        }
        {
            pattern: '^git\+(https?://)'
            replacement: '$1'
            scp: false
        }
        {
            pattern: '^https?://'
            replacement: '$0'
            scp: false
        }
    ]

    let has_scheme = $remote_url | str contains "://"
    mut browser_url = ""
    for rule in $rules {
        let matches_pattern = $remote_url =~ $rule.pattern
        let matches_scheme = not $rule.scp or not $has_scheme
        if $matches_pattern and $matches_scheme {
            $browser_url = $remote_url | str replace --regex $rule.pattern $rule.replacement
            break
        }
    }

    $browser_url
    | str replace --regex '^(https?://)([^/@]+@)?' '$1'
    | str replace --regex '\.git/?$' ''
}

def branch_prompt [] {
    let user = whoami | str trim
    let hostname = hostname | str trim

    let path_color = (if (is-admin) { ansi red_bold } else { ansi green_bold })
    let separator_color = (if (is-admin) { ansi light_red_bold } else { ansi light_green_bold })
    let colored_sep = $"($separator_color)(char path_sep)"

    def color_path [] {
        $"($path_color)($in)" | str replace --all (char path_sep) $"($colored_sep)($path_color)"
    }

    def color_path_gitignore [repo_root path_relative_to_repo path_color colored_sep] {
        let sep = (char path_sep)
        let parts = ($path_relative_to_repo | split row $sep | where {|part| $part != "" })
        mut accumulated_path = ""
        mut paths = []
        for part in $parts {
            $accumulated_path = if $accumulated_path == "" {
                $part
            } else {
                $accumulated_path | path join $part
            }
            $paths = ($paths | append { component: $part, path: $accumulated_path })
        }

        let input = $paths | each {|entry| $"($entry.path)/(char nul)" } | str join
        let repo_root_abs = $repo_root | path expand
        let ignored_response = ($input | ^git -C $repo_root_abs check-ignore --stdin -z | complete)
        let ignored_paths = if $ignored_response.exit_code == 0 {
            $ignored_response.stdout | split row (char nul)
        } else {
            []
        }

        $paths | each {|entry|
            let candidate = $"($entry.path)/"
            let color = if $candidate in $ignored_paths { ansi grey } else { $path_color }
            $"($colored_sep)($color)($entry.component)(ansi reset)"
        } | str join ""
    }

    mut dir = $env.PWD | relative_to_home

    let branch_response = git branch --show-current | complete
    let prompt = if $branch_response.exit_code == 0 {
        let branch_response_lines = $branch_response.stdout | str trim | lines
        let branch = if ($branch_response_lines | length) == 0 {
            let hash = ^git rev-parse --short HEAD | str trim
            $"#($hash)"
        } else {
            $branch_response_lines.0
        }
        let repo_root_abs = ^git rev-parse --show-toplevel | complete | get stdout | str trim
        let repo_root = $repo_root_abs | relative_to_home
        let repo_parent = $repo_root | path dirname
        let repo_name = ^basename $repo_root
        let path_relative_to_repo = match ($dir | path relative-to $repo_root) {
            "" => "",
            $relative => $relative
        }

        let superproject_root = ^git rev-parse --show-superproject-working-tree | str trim
        let is_submodule = $superproject_root != ""
        let repo_name_color = if $is_submodule { ansi cyan } else { $path_color }

        let remote_url = ^git config --get remote.origin.url | complete | get stdout | str trim
        let browser_url = git-browser-url $remote_url
        let repo_name_with_link = if $browser_url == "" {
            $repo_name
        } else {
            $browser_url | ansi link --text $repo_name
        }

        let no_changes = (git diff-index --quiet HEAD -- | complete | get exit_code) == 0
        let staged = (git diff --staged --quiet | complete | get exit_code) == 1

        let staged_mark = if $staged { $"(ansi yellow)●(ansi reset)" } else { "" }
        let color = if $no_changes { ansi grey } else { ansi xterm_gold3b }

        let branch_info = $"(ansi grey)\((ansi reset)($color)($branch)(ansi reset)($staged_mark)(ansi grey)\)(ansi reset)"

        let colored_path = if $path_relative_to_repo == "" {
            ""
        } else {
            color_path_gitignore $repo_root $path_relative_to_repo $path_color $colored_sep
        }

        if $is_submodule {
            let superproject_path = $superproject_root | relative_to_home
            let superproject_parent = $superproject_path | path dirname
            let superproject_name = $superproject_path | path basename
            let superproject_remote = ^git -C $superproject_root config --get remote.origin.url | complete | get stdout | str trim
            let superproject_browser_url = git-browser-url $superproject_remote
            let superproject_name_with_link = if $superproject_browser_url == "" {
                $superproject_name
            } else {
                $superproject_browser_url | ansi link --text $superproject_name
            }

            let superproject_branch_response = (^git -C $superproject_root branch --show-current | complete)
            let superproject_branch = if ($superproject_branch_response.stdout | str trim | is-empty) {
                let hash = ^git -C $superproject_root rev-parse --short HEAD | str trim
                $"#($hash)"
            } else {
                $superproject_branch_response.stdout | str trim
            }

            let superproject_status = (
                ^git -C $superproject_root status --porcelain=v1 --untracked-files=no --ignore-submodules=dirty
                | lines
            )
            let superproject_no_changes = ($superproject_status | is-empty)
            let superproject_staged = $superproject_status | any {|line| ($line | split chars | first) != " " }
            let superproject_staged_mark = if $superproject_staged { $"(ansi yellow)●(ansi reset)" } else { "" }
            let superproject_color = if $superproject_no_changes { ansi grey } else { ansi xterm_gold3b }
            let superproject_branch_info = $"(ansi grey)\((ansi reset)($superproject_color)($superproject_branch)(ansi reset)($superproject_staged_mark)(ansi grey)\)(ansi reset)"

            let submodule_relative_path = $repo_root_abs | path relative-to $superproject_root
            let submodule_parent_relative = $submodule_relative_path | path dirname
            let colored_submodule_parent = if $submodule_parent_relative == "" {
                ""
            } else {
                color_path_gitignore $superproject_root $submodule_parent_relative $path_color $colored_sep
            }
            let submodule_root_component = $"($colored_sep)(ansi cyan)($repo_name_with_link)(ansi reset)"

            $"($superproject_parent | color_path)($colored_sep)($path_color)($superproject_name_with_link)($superproject_branch_info)($colored_submodule_parent)($submodule_root_component)($branch_info)($colored_path)"
        } else {
            $"($repo_parent | color_path)($colored_sep)($repo_name_color)($repo_name_with_link)($branch_info)($colored_path)"
        }
    } else {
        $dir | color_path
    };

    # ! TMP
    let prompt = $"(ansi grey)($user)@($hostname)(ansi reset):($prompt)"

    if ($prompt | ansi strip | str length) > 50 {
        $"(ansi cyan)╭╴(ansi reset)($prompt)\n(ansi cyan)╰╴(ansi reset)"
    } else {
        $prompt
    }
}


export def --env present [] {
    $env.PROMPT_COMMAND = {|| branch_prompt }
    let hostname = (try { open /etc/hostname | str trim } catch { "" })
    let m = match ($hostname | str trim) {
        "luca-VivoBook-ASUSLaptop-X580GD-N580GD" => $"  (ansi green_bold)Luca Ciucci @ Bugseng(ansi reset) <(ansi blue)luca.ciucci@bugseng.com(ansi reset)> <https://bugseng.com/>",
        _ => $"  (ansi green_bold)Luca Ciucci(ansi reset) <(ansi blue)luca.ciucci99@gmail.com(ansi reset)> <https://lucaciucci.github.io/>",
    }
    print $m
    jerusalem_virus
}

def jerusalem_virus [] {
    let weekend_days = {
        "Saturday": "SaturDay",
        "Sunday": "SunDay",
    }
    let today = (date now | format date "%A")
    if ($today in $weekend_days) {
        print $"(ansi grey)Today is (ansi red)($weekend_days | get $today)(ansi grey)! Why do you work so hard? (ansi bo)All work and no play make you a dull boy(ansi reset)(ansi grey)! Come on! Let's go out and have some fun!(ansi reset)"
    }
}

# Create a symlink
export def symlink [
    existing: path   # The existing file
    link_name: path  # The name of the symlink
] {
    # from the cookbook: https://www.nushell.sh/blog/2023-08-23-happy-birthday-nushell-4.html#crossplatform-symlinks-kubouch

    let existing = ($existing | path expand -s)
    let link_name = ($link_name | path expand)

    if $nu.os-info.family == 'windows' {
        if ($existing | path type) == 'dir' {
            ^mklink /D $link_name $existing
        } else {
            ^mklink $link_name $existing
        }
    } else {
        ^ln -s $existing $link_name | ignore
    }
}

# Explain the command using explainshell.com
export def explain [
    ...args
] {
    let command = $args | str join " " | str trim

    let url_arg = $command
        | str replace "%" "%25"
        | str replace " " "%20"
        | str replace "&" "%26"
        | str replace "|" "%7C"
        | str replace ";" "%3B"
        | str replace "(" "%28"
        | str replace ")" "%29"
        | str replace "{" "%7B"
        | str replace "}" "%7D"
        | str replace "[" "%5B"
        | str replace "]" "%5D"
        | str replace "<" "%3C"
        | str replace ">" "%3E"
        | str replace "#" "%23"
        | str replace "@" "%40"
        | str replace "$" "%24"
        | str replace "^" "%5E"
        | str replace "`" "%60"
        | str replace "\"" "%22"
        | str replace "'" "%27"
        | str replace "\\" "%5C"
        | str replace "/" "%2F"
        | str replace ":" "%3A"
        | str replace "=" "%3D"
        | str replace "?" "%3F"
        | str replace "!" "%21"
        | str replace "+" "%2B"
        | str replace "," "%2C"
        | str replace "." "%2E"
        | str replace "~" "%7E"

    let url = "https://explainshell.com/explain?cmd=" + $url_arg

    start $url
}

const dev_aliases = {
    "uni": "~/workspace/uni/",
    "nm4p": "~/workspace/uni/courses/nm4p/",
    "e-birb": "~/workspace/e-birb/",
    "e-light": "~/workspace/e-birb/repos/e-light"
}

def ws_aliases [] {
    $dev_aliases | items { |k, v|
        {
            value: $k
            description: $v
        }
    }
}

export def --env "ws" [ws: string@ws_aliases] {
    assert ($ws in $dev_aliases) $"no workspace alias for ($ws)"
    cd ($dev_aliases | get $ws)
}


# Make and change dir
#
# Alias to `mkdir $dir; cd $dir`
export def --env cdk [dir: path] {
    mkdir $dir
    cd $dir
}

# Show the publication and synchronization state of every local branch.
#
# By default this compares against locally cached remote-tracking refs. Use
# `git branch-status --fetch` when the result must include the latest remote
# state; this runs `git fetch --all --prune` first.
export def "git branch-status" [
    --fetch (-f) # Fetch and prune remotes before checking branch state
] {
    let repository = (^git rev-parse --is-inside-work-tree | complete)
    if $repository.exit_code != 0 or ($repository.stdout | str trim) != "true" {
        error make {msg: "git branch-status must be run inside a Git worktree"}
    }

    if $fetch {
        ^git fetch --all --prune | ignore
    }

    let current_branch = (^git branch --show-current | str trim)
    let ref_format = ('%(refname:short)' + (char tab) + '%(upstream:short)')
    let branches = (
        ^git for-each-ref --format $ref_format refs/heads
        | lines
        | each {|line|
            let fields = ($line | split row (char tab))
            {
                branch: ($fields | first)
                upstream: ($fields | get 1 | default null | if $in == "" { null } else { $in })
            }
        }
    )

    $branches | each {|branch|
        let base = {
            branch: $branch.branch
            current: ($branch.branch == $current_branch)
            upstream: $branch.upstream
            published: ($branch.upstream != null)
            ahead: null
            behind: null
            status: "unpublished"
        }

        if $branch.upstream == null {
            $base
        } else {
            let comparison = (
                ^git rev-list --left-right --count $"($branch.branch)...($branch.upstream)"
                | complete
            )

            if $comparison.exit_code != 0 {
                $base | upsert status "missing-upstream"
            } else {
                let counts = (
                    $comparison.stdout
                    | str trim
                    | split column (char tab) ahead behind
                    | first
                    | update ahead { into int }
                    | update behind { into int }
                )
                let status = if $counts.ahead == 0 and $counts.behind == 0 {
                    "up-to-date"
                } else if $counts.behind == 0 {
                    "ahead"
                } else if $counts.ahead == 0 {
                    "behind"
                } else {
                    "diverged"
                }

                $base
                | upsert ahead $counts.ahead
                | upsert behind $counts.behind
                | upsert status $status
            }
        }
    }
}

export def friendly-path [
    path?: path      # The path to display (defaults to current directory)
    --force (-f)     # Allow non-existent paths (will check git from nearest existing parent)
]: nothing -> string {
    # Use provided path or current directory
    let target_path = if ($path | is-empty) {
        $env.PWD
    } else {
        $path | path expand
    }

    # Find the first existing directory (for git checks)
    let existing_dir = if ($target_path | path exists) {
        if ($target_path | path type) == "dir" {
            $target_path
        } else {
            $target_path | path dirname
        }
    } else if $force {
        # Recursively find the first existing parent directory
        mut check_path = $target_path | path dirname
        while not ($check_path | path exists) and ($check_path != "/" and $check_path != "~") {
            $check_path = ($check_path | path dirname)
        }
        if ($check_path | path exists) {
            $check_path
        } else {
            error make {msg: $"No existing parent directory found for: ($target_path)"}
        }
    } else {
        error make {msg: $"Path does not exist: ($target_path)"}
    }

    # Convert to home-relative path
    let dir = $target_path | relative_to_home

    # Check if we're in a git repo by running git in the existing directory
    let branch_response = (do --ignore-errors {
        cd $existing_dir
        ^git branch --show-current
    } | complete)
    
    if $branch_response.exit_code == 0 {
        # We're in a git repo
        let branch_lines = $branch_response.stdout | str trim | lines
        let branch = if ($branch_lines | length) == 0 {
            # Detached HEAD - use short commit hash
            let hash_response = (do --ignore-errors { 
                cd $existing_dir
                ^git rev-parse --short HEAD 
            } | complete)
            if $hash_response.exit_code == 0 {
                $"#($hash_response.stdout | str trim)"
            } else {
                "unknown"
            }
        } else {
            $branch_lines.0
        }
        
        # Get repo root and build the path
        let repo_root_response = (do --ignore-errors { 
            cd $existing_dir
            ^git rev-parse --show-toplevel 
        } | complete)
        
        if $repo_root_response.exit_code != 0 {
            # Shouldn't happen if we got a branch, but fallback to simple path
            return $dir
        }
        
        let repo_root_abs = $repo_root_response.stdout | str trim
        let repo_root = $repo_root_abs | relative_to_home
        let repo_parent = $repo_root | path dirname
        let repo_name = $repo_root_abs | path basename
        
        let path_relative_to_repo = match ($target_path | path relative-to $repo_root_abs) {
            "" => "",
            $relative => $"(char path_sep)($relative)"
        }
        
        # Build the friendly path: ~/parent/repo(branch)/subpath
        $"($repo_parent)(char path_sep)($repo_name)\(($branch)\)($path_relative_to_repo)"
    } else {
        # Not in a git repo, just return the home-relative path
        $dir
    }
}

const here = path self

export def --wrapped "peak-mem" [...command: string]: nothing -> filesize {
    bash ($here | path dirname | path join "measure.sh") ...$command
    sleep 0.2sec
    let max = (open /sys/fs/cgroup/measure/memory.peak | into int) * 1b
    sudo rmdir /sys/fs/cgroup/measure
    $max
}

export def progress [ ] {
    use std repeat

    let data = $in | collect
    let n = $data | length
    let n_str = $n | into string

    # progress bar width
    let w = 60

    $data | enumerate | each {|it|
        let n = ($it.index / $n * $w) | math ceil
        let index_str = $it.index | into string
        let index_str = (" " | repeat (($n_str | str length) - ($index_str | str length)) | str join) + $index_str
        print --no-newline $"[('#' | repeat $n | str join)(' ' | repeat ($w - $n) | str join)] \(($index_str)/($n_str)\)\r"
        $it.item
    }
    print ""
}

# Reduce lesson video size
#
# This function uses ffmpeg to reduce the size of lesson videos by lowering
# their resolution, frame rate, and audio quality. It processes the input video
export def reduce-lesson-video [
    video: path  # path to the video file
    output?: path # optional output path
    --subtitles: path # optional subtitles file
] {
    if not ($video | path exists) {
        panic $"file ($video) does not exist"
    }

    let output = if $output == null {
        #let ext = $video | split row "." | last
        let no_ext = $video | split row "." | slice 0..=-2 | str join "."
        $"($no_ext)-reduced.mkv"
    } else {
        $output
    }

    let args = [
        -i $video
    ]

    let args = if $subtitles != null {
        $args ++ [
            -i $subtitles
            -c:s srt # -c:s mov_text for mp4??
            -map 0:v
            -map 0:a
            -map 1:s?
        ]
    } else {
        $args
    }

    let args = $args ++ [
        # maximum 4 hours, log videos are certainly garbage where I forgot to stop recording
        -t "04:00:00"

        # Use x265 codec, not super popular since it is GNU licensed, but it is the best I'm aware of
        -vcodec libx265

        # options to reduce video quality:
        -crf 30          # lessons are mostly static content so we reduce quality a lots
        -r 5             # limit to 5 FPS for the same reason
        -vf scale=960:-2 # reduce resolution to 960px wide, keep aspect ratio (divisible by 2)

        # options to reduce audio quality:
        -acodec aac # use AAC codec
        -b:a 64k    # reduce audio bitrate to 64k

        # ChatGPT told me to add this to help with jumping around in the video
        -movflags +faststart

        # output file
        $output

        # logging options:
        #-v warning
        #-loglevel error
        #-hide_banner
    ]

    ^ffmpeg ...$args
}

export def spawn-command [
    command: string,
    ...args,
] {
    job spawn --description $command {
        ^$command ...$args
    }
}

export def --env "source bash" [
    script: path # The bash script to source
] {
    # TODO or just "env"?
    let entries = ^bash -c $"source ($script); printenv"
        | lines
        | split column "=" key value -n 2

    mut new_env = {}

    let excluded = ["PWD", "OLDPWD", "SHLVL", "_", "SHELL"]

    for entry in $entries {
        if $entry.key in $excluded {
            continue
        }
        $new_env = $new_env | insert $entry.key $entry.value
    }

    $new_env | load-env
}

export def --env "eval bash env" [
    commands: string # The bash command to run
] {
    # TODO or just "env"?
    let entries = ^bash -c $"($commands); printenv"
        | lines
        | split column "=" key value -n 2

    mut new_env = {}

    let excluded = ["PWD", "OLDPWD", "SHLVL", "_", "SHELL"]

    for entry in $entries {
        if $entry.key in $excluded {
            continue
        }
        $new_env = $new_env | insert $entry.key $entry.value
    }

    $new_env | load-env
}


export def "to-clipboard" []: string -> nothing {
    $in | ^xclip -selection clipboard
}

export def "from-clipboard" []: nothing -> string {
    ^xclip -selection clipboard -o
}
