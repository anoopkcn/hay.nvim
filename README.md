# hay.nvim

Find files and search their contents in Neovim with [Hay](https://github.com/anoopkcn/hay). The picker shows a prompt at the top of the editor and a list of matches below it.

## Setup

Use a build of Hay that accepts a file or directory before the search options and supports `--literal` and `--ignore-case` in JSON sessions. Check that `hay --help` lists `hay [path] --session [options]`. Both pickers require JSON sessions.

To build Hay from source, run `zig build --release` in the Hay checkout and add its `zig-out/bin` directory to your `PATH`.

If you keep this checkout in `~/develop/hay.nvim`, add the following to `init.lua`. Omit the first line if your plugin manager already loads the plugin.

```lua
vim.opt.runtimepath:prepend(vim.fn.expand("~/develop/hay.nvim"))

vim.keymap.set("n", "<leader>ff", function()
    require("hay").find_files()
end, { desc = "Find files" })

vim.keymap.set("n", "<leader>fg", function()
    require("hay").grep()
end, { desc = "Fuzzy grep" })

vim.keymap.set("n", "<leader>fw", function()
    require("hay").grep({ query = vim.fn.expand("<cword>") })
end, { desc = "Grep word under cursor" })

vim.keymap.set("n", "<leader>fW", function()
    require("hay").grep({ query = vim.fn.expand("<cWORD>") })
end, { desc = "Grep WORD under cursor" })
```

## Choose what to search

Both pickers start in the current window's working directory. Use `path` to search a directory or to restrict grep to one saved file. Relative paths start at `cwd` if you set it. Absolute paths and paths starting with `~/` also work.

```lua
local hay = require("hay")

hay.find_files({ path = "nvim", query = "init" })
hay.grep({ path = "nvim", query = "mytext" })
hay.grep({ path = "nvim/init.lua", query = "mytext" })
```

Each call opens a picker. To search the current file, pass its name before the picker opens.

```lua
require("hay").grep({ path = vim.api.nvim_buf_get_name(0) })
```

Hay uses fuzzy matching by default. Set `literal = true` to match a substring, including spaces and punctuation, in input order. Literal matches are case-sensitive. Set `ignore_case = true` to ignore ASCII case with either matching mode.

```lua
require("hay").grep({ path = "src", query = "readConfig(", literal = true, ignore_case = true })
```

## Find a file

Press `<leader>ff` and start typing. For example, `hypck` matches `lua/hay/picker.lua`.

| Key | Action |
|---|---|
| `Ctrl-n` or `Down` | Move down. |
| `Ctrl-p` or `Up` | Move up. |
| `Tab` | Mark or unmark the current file and move down. |
| `Shift-Tab` | Mark or unmark the current file and move up. |
| `Enter` | Open the marked files, or the current file if none are marked. |
| `Ctrl-q` | Open a quickfix list with the marked files, or the current file if none are marked. |
| `Esc` or `Ctrl-c` | Close the picker and discard the marks. |

A `+` marks each selected file. The count beside the prompt includes files hidden by the current query, so you can mark files across several searches. Press `Enter` to open the first file you marked in the original window. Neovim adds the rest to the buffer list in the order you marked them.

By default Hay searches the current window's working directory, skips hidden files and respects Git ignore rules. It shows up to 128 paths per query. You can choose a directory and an initial query, include hidden files with `hidden = true` or skip ignore rules with `no_ignore = true`.

```lua
require("hay").find_files({ cwd = "~/develop", query = "initlua" })
```

The first search starts a Hay process. Reopening the picker with an empty prompt shows the cached list immediately while Hay checks for file changes in the background. You can keep typing during the scan. Both `Enter` and `Ctrl-q` wait for the updated results. If the selected file disappears, the picker stays open. Marks clear when you close the picker.

Switching directories or changing the scan or matching options replaces the file search process. If a process exits unexpectedly during a search, the plugin retries once. Exiting Neovim or calling `require("hay").stop_files()` releases the file cache.

## Search file contents

Press `<leader>fg` and type a few characters from a line. For example, `rdcfg` finds `readConfig(value)`. Add another term after a space to require both terms on the same line. A term with an uppercase letter is case-sensitive.

With the cursor on `readConfig` in `readConfig(value)`, press `<leader>fw` to search for `readConfig` or `<leader>fW` to include the punctuation and search for `readConfig(value)`. You can edit either query.

Each row shows the path, line number, byte column and matching text. Use the same movement and marking keys as file search. Press `Enter` to jump to the first matched character. If you mark results, `Enter` opens the first one and puts all marked locations in the quickfix list.

Press `Ctrl-q` to open the quickfix window without jumping to a match. The list contains the marked locations in marking order, or the current match if you have no marks.

By default grep returns up to 32 matches. You can increase the memory budget for a larger tree.

```lua
require("hay").grep({ cwd = "~/develop", memory = 1024 })
```

| Option | Default | Meaning |
|---|---|---|
| `cwd` | Window's working directory | Base directory for relative paths. |
| `path` | `cwd` | Directory or single file to search. |
| `query` | `""` | Initial text in the prompt. |
| `literal` | `false` | Match an exact substring. |
| `ignore_case` | `false` | Ignore ASCII case even when the query contains uppercase letters. |
| `memory` | `256` | MiB for text and line indexes. Hay searches files beyond the budget from disk. |
| `max_file_size` | `1048576` | Maximum file size in bytes. |
| `limit` | `32` | Number of results to show, from 1 to 128. |
| `hidden` | `false` | Include dotfiles and hidden directories. |
| `no_ignore` | `false` | Skip Git ignore rules. |

Grep reads saved UTF-8 files. Unsaved buffer edits are excluded. You can name a hidden or ignored file directly. If you pass an empty path or a path that does not exist, the picker reports an error. Results can appear during the initial scan. Enter waits for the current query to finish so it opens the final selection. The picker refreshes on save and checks for external changes when you reopen it.

Hay keeps separate processes for directory grep and single-file grep. Searching the current file leaves the project cache ready for the next search. Each process remembers one target. Changing its target, scan settings or matching options replaces that process. Changing the query or result limit reuses it. Call `require("hay").stop_grep()` to release both caches. Exiting Neovim also stops both processes.

## Tests

Run the integration tests from this directory with the [required Hay build](#setup) on your `PATH`.

```sh
nvim -l tests/run.lua
```

To compare a fresh file picker with a reopened one, measure the time until the first results reach the buffer and the time until the background refresh finishes. Both benchmarks exclude drawing the terminal screen.

```sh
nvim --headless -u NONE -i NONE -n -l tests/bench_files.lua ~/develop
```

For grep, choose a source tree that fits in the cache and queries with matches. This measures the time from editing the prompt through updating the result buffer and its highlights. Each run starts a new session, waits for loading, types the query without its last character and times the last edit. The second measurement goes back one character and repeats the edit.

```sh
nvim --headless -u NONE -i NONE -n -l tests/bench_grep.lua ../hay/src query match
```

## License

hay.nvim uses the [MIT license](LICENSE).
