<p align="center">
  <img src="docs/images/vorkurs-icon.png" width="128" alt="Vorkurs Orbit app icon">
</p>

# Vorkurs

Vorkurs is a native macOS menu-bar app that gives MCP clients such as Dot scoped
access to your Mac apps and local notes. You choose which integrations are enabled
and what each client can read or change.

![Vorkurs Clients pane showing per-integration permissions for an example assistant](docs/images/vorkurs-clients.png)

## Integrations

| Integration | What Vorkurs exposes |
| --- | --- |
| Apple Mail | Search and read the local mail archive, create drafts, and send a message after local approval. |
| Apple Calendar | List calendars and events, and create or update personal events. |
| Apple Notes | Search and read accessible notes, and create plain-text notes. |
| Things 3 | Read lists, tasks, and projects, and create basic tasks and projects. |
| Apple Reminders | List, search, create, update, and complete or reopen ordinary reminders. |
| Obsidian | List, search, and read Markdown notes in one selected local vault. |

## Run locally

1. Build Vorkurs and launch the signed app. Choose **Open Vorkurs** from the menu bar.
2. Open **Integrations** and connect the sources you want to use. For Obsidian,
   choose a vault folder and keep any synced notes downloaded on this Mac.
3. Open **Clients**, create a separate credential for each client, and set its
   permissions. Copy the credential to the client's secure configuration.
4. Connect the client to the Streamable HTTP endpoint at
   `http://127.0.0.1:8765/mcp`. A remote executor can use a private HTTPS proxy
   such as Tailscale Serve.

For Dot, configure the connection on the Mac that will execute its tasks. See the
[connection guide](skills/vorkurs/references/connection.md) and
[operating instructions](docs/operation.md).

Mail sending requires approval for the exact prepared message in **Approvals**.
The local mail index includes coverage information so clients can distinguish
partial search results from a completed scan. Notes and Things support reading
and creation. Obsidian supports reading and works with the Obsidian app closed.

## Build and test

The project targets macOS 27 and uses Xcode 27. The Xcode project uses an Apple
Development signing identity. Select your development team if building on another
Mac.

```sh
./scripts/build.sh
./scripts/test.sh
./scripts/package.sh
```

Build defaults live in [Config/build.yaml](Config/build.yaml).
`VORKURS_CONFIGURATION` and `VORKURS_SCHEME` override those defaults.
`scripts/package.sh` builds archives from the signed app and the Vorkurs skill.
See [verification](docs/verification.md) for completed checks and
[integration fixtures](docs/integration-fixtures.md) for native API limits.

## License

Vorkurs source code and documentation are available under the
[Apache License 2.0](LICENSE). The app icon, menu bar glyphs, and other branding
assets listed in the [artwork license](ARTWORK-LICENSE.md) have separate terms.
Third-party components retain their own licenses.
