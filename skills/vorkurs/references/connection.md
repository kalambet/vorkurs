# Connection

For a tailnet deployment, use the private Streamable HTTP endpoint configured
for the Mac running Vorkurs. Replace the placeholders below with your own
values; the endpoint is not a public service.

`https://<device>.<tailnet>.ts.net:<https-port>/mcp`

## First-run flow

1. Identify the executing computer. Prefer the Mac running Vorkurs.
   From iPhone/iPad or another Mac, ask Dot to start a local task on that Mac.
   If local access is missing, have the user open Dot's profile in ChatGPT desktop
   on the Vorkurs Mac → Computers → Your computer → Allow access and confirm.
   This grant must come from the user; a skill cannot supply it.
2. Check whether Vorkurs tools already exist in that local task. If present, call
   `vorkurs_status`. A successful call skips configuration; an error requires
   troubleshooting the reported cause, not creating duplicate connections.
3. If absent, use the desktop MCP setup below. Configuration can be performed
   by an authorized local task only when its available tools and policy permit
   it. There is no assumed Dot-specific MCP installation API. Preserve unrelated
   servers and settings. If client access is blocked, guide the user manually;
   do not switch interfaces to evade that block.
4. Identify the actual authentication controls before generating a credential.
   Ask for field labels/options only. In Open Vorkurs → Clients, have the user
   identify the credential used by Dot or create one if the executor is new.
   Grant Read only for the integrations required for onboarding. Older builds
   use Settings → Connections with Allow writes off. Copy the token directly
   into the supported secure client authentication flow.
   Do not read the clipboard, print credentials, or request them in chat. If
   there is no suitable token field, establish the documented secure local
   configuration method before proceeding. Never substitute no authentication.
5. Save/restart the client as required and open a fresh local task. Verify actual
   `vorkurs_status` and `calendar_list_calendars` calls. Report the executing Mac,
   permission state and index coverage; do not send mail or create test events.
6. Install/enable this skill package if not already available. Uploading the ZIP
   does not itself configure MCP. Ask the user to select the installed Vorkurs
   skill when automatic discovery does not find it.
7. Test from the other Mac, then iPhone, then iPad using the same Dot:
   “Use Vorkurs in a local task on the Mac running Vorkurs. Call vorkurs_status and report
   archive coverage. Then list my calendars. Make no changes.”
   Record each device's result independently. Confirm the local task executed
   on the Vorkurs Mac; a successful host probe does not prove mobile operation.
   These messaging devices do not each need a Vorkurs credential when all tools
   execute on the Vorkurs Mac. A separate direct executor on the other Mac needs its
   own MCP configuration, Tailscale reachability and per-client credential.

Stop setup at the next missing user action, with a precise instruction and
expected result. Resume from that point after the user responds. If the UI differs,
ask what controls are visible rather than inventing fields. Leave device checks
pending until actual results are observed. Read-only onboarding is sufficient;
write access can be enabled separately when the user requests it.

## Desktop MCP configuration

On the Mac executing local tasks, open ChatGPT Settings → MCP servers → Add
server → Streamable HTTP. Set the endpoint above, save and restart as required
by that client. The executing Mac needs access to the same tailnet. Obtain a
per-client credential through Open Vorkurs → Clients. Inspect the actual
client's authentication controls rather than assuming a particular token field.

The documented local configuration supports `bearer_token_env_var` and a local
`http_headers_helper`. Prefer a Keychain-backed helper when available. A shell
`export` alone does not make an environment variable available to a desktop app.
A non-secret configuration example is below. Substitute the host and port from
your private Serve configuration before using it.

```toml
[mcp_servers.vorkurs]
url = "https://<device>.<tailnet>.ts.net:<https-port>/mcp"
bearer_token_env_var = "VORKURS_MCP_TOKEN"
```

The token must be supplied securely to the actual desktop executor; this example
does not provision it. ChatGPT web's custom-server form is not a substitute for
this local fixed-bearer setup.
Do not paste tokens into a conversation or into this skill package. A separate
credential lets each client be revoked independently. Enable write access only
when needed for calendar changes, draft creation or approved sends.

For Dot, allow the Mac under the Dot's Computers section and keep that Mac online
with ChatGPT and Vorkurs running. A request from a phone/iPad can then be carried
out in a local task on the connected Mac. This is different from assuming that
the phone's ChatGPT app itself executes arbitrary MCP HTTP requests.

Verify `vorkurs_status` from the actual local task before using other tools. If
tools are unavailable, check the selected execution environment and installed
connection. Uploading the skill alone does not install or authenticate MCP.
Do not substitute a public endpoint, change tailnet policy, or enable Funnel.

Reference: https://learn.chatgpt.com/docs/dots/computers-and-apps
Reference: https://learn.chatgpt.com/docs/extend/mcp
