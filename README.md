# chezmoi-workbench.nvim

Review and manage your [chezmoi](https://www.chezmoi.io/) files without leaving Neovim. The workbench shows files where the chezmoi source and the live file differ. You can review individual changes, apply a source file, bring live changes back into the source, track new files, and work with the source repository's Git history.

**Under development:** The main text-file workflows are usable, but the interface and supported file types may change. Preview whole-file actions before confirming them, especially for templates.

## Install

You need Neovim, `chezmoi` and `tar` on your `PATH`, and [DiffBandit](https://github.com/CoreyKaylor/diffbandit.nvim). DiffBandit is a temporary dependency; support for Neovim's built-in diff tools is planned.

If you use `vim.pack`, available in Neovim 0.12 and later, add this to your `init.lua`:

```lua
vim.pack.add({
  "https://github.com/CoreyKaylor/diffbandit.nvim",
  "https://github.com/ranjithshegde/chezmoi-workbench.nvim",
})

require("chezmoi_workbench").setup()
```

## Review a changed file

1. Run `:ChezmoiWorkbench` to open the list of changed managed files.
2. Move to a file and press `Enter` to open its diff.
3. Use `]c` and `[c` to move between changes, or `]f` and `[f` to open the next or previous reviewable file in the workbench list. For an ordinary text file, press `>>` to copy a change from chezmoi source to the live file, or `<<` to copy a live change back to the source.
4. Save the edited buffer with `:w`. Press `q` to close the diff.

Hunk actions change buffers, so save the source or live buffer when you want to keep an edit. File navigation keeps unsaved buffer edits available. `u` undoes a hunk action. The list shows a reason beside files that cannot be reviewed; file navigation skips them and folder rows.

## Review a managed folder

If a managed folder contains changed files, it appears in the workbench list. Press `Enter` on the folder to compare chezmoi's rendered folder with the live folder in DiffBandit. The overview is read-only. Expand directories with `Enter` or `Space`, and open a file pair with `Enter` to inspect its diff.

The folder view has actions for one selected file at a time:

| Key | Action |
| --- | --- |
| `a` | Track a live-only regular file with chezmoi. |
| `A` | Preview and confirm applying a managed file to live. |
| `U` | Preview and confirm updating an ordinary source file from live. For a template, open the source pane for editing. |
| `S` | Stage the selected managed source file in the chezmoi source repository. |
| `R` | Rebuild the rendered folder and compare again. |
| `q` | Close the folder view. |

Use `R` after editing a template source or changing chezmoi data. Actions on the folder itself are unavailable; select an individual file.

## Work with templates

Press `Enter` on a template to see its source, its rendered result, and the live file in three panes. This lets you compare what chezmoi would write with what is currently on disk.

- Use `>>` to copy a rendered change to the live file, then save the live buffer.
- To bring a live change into the template, place the cursor on the change in the live pane and press `<leader>ct`. This works when the change maps clearly to literal template text.
- For changes involving a template expression or an unclear match, press `<leader>ce` in the live pane to focus the template source and edit it yourself.

Saving the template source refreshes the rendered comparison. After changing chezmoi data, press `<leader>cr` in the source pane to refresh it manually. Rendered changes cannot be copied to live while that view is stale.

## Apply, update, and track files

In the changed-file list:

| Key | Action |
| --- | --- |
| `A` | Preview and confirm applying the selected source file to live. Templates are rendered first. |
| `U` | Preview and confirm replacing an ordinary source file with the live file. For a template, open its source pane for editing. |
| `F` | Stop managing an ordinary file while keeping the live file. You must type its exact path to confirm. |
| `t` | Browse a directory for files that chezmoi does not manage yet. |
| `r` / `?` / `q` | Refresh the list, show help, or close it. |

For example, if you edited a managed file outside chezmoi and want the entire live version as the new source, select it and press `U`. Review the preview before confirming, since this replaces the source file.

To track a new file, run `:ChezmoiWorkbenchUntracked ~/.config`, navigate with `Enter` and `h`, then press `a` on a regular text file. You can also press `t` in the changed-file list and choose a directory. Adding a file does not recursively add its directory.

## Source repository Git actions

Press `g` in the changed-file list, or run `:ChezmoiWorkbenchGit`, to open DiffBandit's Git menu for your chezmoi source repository. The menu includes change review, staging, commits, history, branch comparison, and checkout.

Press `p` to confirm a pull or `P` to confirm a push. The same actions are available as `:ChezmoiWorkbenchPull` and `:ChezmoiWorkbenchPush`. Opening a view does not commit or push anything.

## Current limits

Review and whole-file apply support existing, unencrypted regular text files. Existing managed directories can be reviewed as read-only rendered folder comparisons, with actions on individual files. Encrypted files, symlinks, binary files, and missing files appear in the list but cannot be reviewed. Whole-file source updates and forgetting a file are limited to ordinary files. Template changes that cannot be mapped safely to literal source text need manual editing.
