---
name: find-claude-code-sessions
description: Use when asked to find, locate, identify or resume a Claude Code session ("find the session X", "which session was about Y", "the session called Z") by its title, ID, project or conversation content. In the desktop app, start with its session tools (`list_sessions`, `search_session_transcripts`); this skill covers the transcript files, the CLI id needed to resume, and how both ids relate.
metadata:
  scope: environment
  system: Claude Code
---

# Finding Claude Code sessions

A session has two ids. The CLI id (`sessionId` in the transcript, used by `claude -r`) names a JSONL transcript under `projects`. The desktop app also gives it an app id (`local_<uuid>`, used in links and by the app's session tools). Know which one you need before searching.

Claude Code stores local conversations as JSONL transcript files under `projects` in its configuration directory. On Windows, the default is `%USERPROFILE%\.claude\projects`; if `CLAUDE_CONFIG_DIR` is set, use that directory instead of `%USERPROFILE%\.claude`. On macOS and Linux, the default is `~/.claude/projects`.

## In the desktop app: use its session tools first

When `list_sessions` and `search_session_transcripts` (the `ccd_session_mgmt` tools) are available, call them first: they return the app id, project folder, state and last activity, and `search_session_transcripts` finds by title or content. Then use the transcript files below only to get the CLI id, to resume in a terminal, or when those tools are not available.

## Find a session by title

1. Determine the configuration directory and transcript folder:

   ```powershell
   $configDir = if ($env:CLAUDE_CONFIG_DIR) {
     $env:CLAUDE_CONFIG_DIR
   } else {
     Join-Path $HOME '.claude'
   }
   $projectsDir = Join-Path $configDir 'projects'
   ```

2. Search JSONL files for the exact title without printing conversation contents:

   ```powershell
   $title = 'Exact session title'
   $files = rg -l -F --glob '*.jsonl' -- $title $projectsDir
   ```

   Each path identifies a transcript. Folders under `projects` represent projects, and their names may encode the original project path. The current conversation also matches when the title was typed in it; step 3 discards it.

3. Confirm the title in the file's title records, especially if the search found multiple results. A session's title is stored as `custom-title` (`customTitle`, set by renaming), `agent-name` (`agentName`) or `ai-title` (`aiTitle`, generated); which ones exist varies, so accept any of them. Extract only the title and ID, not conversation messages:

   ```powershell
   foreach ($file in $files) {
     $record = Get-Content -LiteralPath $file |
       ForEach-Object { try { $_ | ConvertFrom-Json } catch { } } |
       Where-Object {
         $_.customTitle -eq $title -or $_.agentName -eq $title -or $_.aiTitle -eq $title
       } |
       Select-Object -First 1
     if ($record) {
       [PSCustomObject]@{
         Title = $title
         SessionId = $record.sessionId
         Transcript = $file
       }
     }
   }
   ```

   The match is exact, so a title with a prefix or suffix (for example `Session <title>`) is not found; search for the text without it. Do not dump the full transcript; it may contain private information.

4. If `rg` is unavailable, use `Get-ChildItem -Recurse -Filter *.jsonl` with `Select-String -SimpleMatch -List` to list only matching file paths.

If no file matches, check whether `CLAUDE_CONFIG_DIR` points elsewhere and whether the requested text is the session title rather than a phrase mentioned in the conversation. `history.jsonl` stores prompt history; it is not a substitute for the transcripts under `projects`.

## Map between the app id and the CLI id

The desktop app keeps one JSON file per session in `%APPDATA%\Claude\claude-code-sessions\<account>\<organization>\local_<uuid>.json`, with `sessionId` (the app id), `cliSessionId` (the CLI id, which names the transcript), `title` and `cwd`. To go from the CLI id found above to the app id, search that folder for the CLI id (`rg -l -F <cli-id> "$env:APPDATA\Claude\claude-code-sessions"`); to go the other way, read `cliSessionId` from the file named after the app id. Read only those fields, not the whole file.

## Resume the session

In a terminal, change to the project directory where the session started and pass its CLI id to the resume command:

```powershell
Set-Location 'C:\path\to\project'
claude -r <session-id>
```

See the official [CLI reference](https://code.claude.com/docs/en/cli-reference) for current options and the [Claude Code directory guide](https://code.claude.com/docs/en/claude-directory) for configuration and `CLAUDE_CONFIG_DIR`.
