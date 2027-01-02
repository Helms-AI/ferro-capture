# Vault implementation plan

The unit of work is a set of captures and their versions. The app, Studio and agents should be able to show what they used.

| Phase | Changes | Acceptance check |
| --- | --- | --- |
| 1. Protect the library | Resolve the same folder, migrate the catalog without discarding the JSON backup, coordinate writers, preserve originals on failed Trash and allocate unique filenames. Bind AI to explicit sources. | Leave two clients open, tag from both and verify both edits survive. Open an older capture, create another, then verify its text never enters the older report. |
| 2. Browse and inspect | Give the macOS Vault a responsive list, optional grid, selection, preview, editable metadata, protected items, filters, saved views and deliberate comparison. Connect Quick Shelf to the saved item. | Find an item using only its text, inspect it, compare two nonadjacent items and return to the same selection. Confirm the empty, missing and filtered states are distinct. |
| 3. Work with agents | Preview and export an exact redacted brief, authorize time-limited reads, check the server and active library over stdio, and support cited analysis. | Check an ungranted, selected, changed, expired and revoked source. Verify that the preview matches the export and an unrelated capture stays out. |
| 4. Find related work | Group captures by time or named session, persist timed video text, index in the background, and review cleanup per item. Extend the core interactions to Windows and Linux. | Search a spoken phrase, jump to it, inspect duplicate candidates, protect a keeper and verify removed items disappear. |
| 5. Verify and deliver | Run host suites, render native layouts against isolated data, exercise the packaged server, check versions and release gates. | Record measured results and platform-specific limitations. |

## Design constraints

Keep the library usable without a model. Resolve source references at the point of use. A plain-text brief does not authorize raw media. Show local copies and shared links as separate actions. Require deliberate action for changes to originals and avoid automatic cleanup of linked imports.

## Using the macOS workspace

1. In Quick Shelf choose **More → Open in Vault**. Use **Ask AI** to attach the saved item in Studio. **More → Add to session** opens its organization form. To collect a series, start a session under **Actions** in Vault before capturing.
2. Use **⌘F** for search. Search results show the matching field or the timestamp of a spoken phrase. Filter by app, session, tag, date, destination or confirmed upload. Use the arrow keys to move, Space for Quick Look and Return for Studio. Use checkboxes or Command-click to select captures across pages. Search changes remove hidden items from the selection.
3. Choose **Organize** for titles, notes, tags or a shared session. **Keep** protects an item from cleanup. A saved view remembers the search, filters and order. It does not freeze the results.
4. Choose two screenshots in order and select **Compare**. Move individual sources up or down, or reverse their order in **Inspect** if necessary. For a recording, use the on-device speech action to make spoken words searchable. Select a cue to jump to it.
5. Use **Ask AI** for offline reports, guides or comparisons. Review the excerpts and provider before sending an open question. Local vision requires a separate opt-in for the original image. Review answers against the numbered sources. A model can misquote or omit evidence.
6. Use **Save to Vault** to keep a draft with the selection, or export Markdown. Open **Actions → Saved drafts** to return to the same versions. A changed or missing source prevents reopening that selection. Saved drafts are separate local copies. Removing a source keeps those copies until you move them to Trash.
7. Review **Agent brief** before copying or saving Markdown. Redaction is best effort. The macOS brief accepts 1–20 distinct captures with up to 2,048 UTF-8 bytes of recognized text per source. Long fields are marked. Only share after checking the preview. The grant covers every local client of the Vault MCP server. Use **Actions → Revoke agent access** at any time. Revoke does not erase previously received text.
8. Use **Review requests** for proposed agent edits. Approving a change invalidates the whole selection. **Actions → Review cleanup** lets you inspect similar captures and retention candidates. Removing a reference keeps its file. Moving a file to Trash requires an eligible original and confirmation.

## Host support

| Workflow | macOS | Linux | Windows |
| --- | --- | --- | --- |
| Inspect captures, edit metadata, keep, compare text and export a brief | Yes | Yes | Yes |
| Grant and revoke time-limited Vault MCP reads | Yes | Yes | Yes |
| AI handoff | Offline helpers and configured providers | AI Studio | Offline redaction |
| Saved views, timestamp search and playback, agent request review, MCP connection test | Yes | No | No |

## Upgrade and recovery

On macOS close older app and MCP processes before upgrading. Back up the entire Vault, including the original media. On first open the new catalog imports existing JSON entries using their IDs. The retained JSON snapshot is not updated by later edits. Avoid running an old writer alongside the new app. If migration fails, preserve both the original data and the catalog, and check folder access before retrying. A failed Trash operation must leave the reference intact.

The selected Vault is shared by the app and new macOS CLI processes unless an explicit `--vault-root` is supplied. Restart an existing MCP process after switching folders. The connection check verifies the MCP server, available tools and library identity. It cannot confirm whether an external client has completed setup. The grant covers Vault tools only. See [AI and MCP](AI_AND_MCP.md#macos-vault-access-for-agents) for the protocol and other permissions.
