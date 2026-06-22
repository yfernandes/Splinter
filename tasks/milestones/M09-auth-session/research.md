# M09 Research: Auth & Session

Research findings for the open questions across M09 tasks.

Sources:
- Context7 Linux-PAM docs for `/linux-pam/linux-pam`, backed by local
  `Linux-PAM_ADG.txt` version 1.7.2 and `/usr/include/security/*.h`
- Context7 polkit docs for `/git_gitlab_freedesktop_org/polkit_polkit`, backed by local
  `/usr/include/polkit-1/{polkit,polkitagent}/*.h`
- Context7 `tuigreet` docs for `/apognu/tuigreet`, as an implementation reference for the
  greetd IPC request/response names
- Installed `pkg-config` metadata for `pam`, `polkit-agent-1`, and `polkit-gobject-1`

Note: this milestone is security-sensitive. Treat this research as design guidance, not as
a substitute for a dedicated security review before marking implementation done.

---

## 1. Overall direction

**Verdict: keep auth code privilege-separated and conversation-oriented.**

The milestone plan's current decisions are still the right shape:

- PAM runs in a short-lived child process, not on the GTK/GLib main loop.
- The UI drives a conversation (`begin` -> `prompt` -> `respond` -> `result`), not a single
  hard-coded password prompt.
- Polkit is not a separate PAM implementation. It has its own agent/session object model; the
  shell's job is to register an agent and relay its prompts safely.
- greetd is a separate greeter deployment mode. It reuses the UI/runtime, but it runs before
  the normal logged-in session exists.

The clean architecture boundary for M09 should be:

```text
Web UI command
  -> Zig auth service state machine
  -> C helper or child process for GObject/PAM-heavy work
  -> subsystem API
```

Secrets should be one-shot values. They may cross the IPC bus as command payloads, but should
not be logged, cached, replayed, put into state snapshots, or exposed as channel state.

---

## 2. PAM helper (M09-T01)

**Verdict: fork-per-attempt is the best default.**

Linux-PAM is designed around an application-provided conversation callback. `pam_start()`
takes a service name, user, `struct pam_conv`, and returns a `pam_handle_t`. The application
then calls `pam_authenticate()`, usually `pam_acct_mgmt()`, and finally `pam_end()`. For a
lock-screen unlock, `pam_open_session()` is probably not needed because the session already
exists; for a login greeter, greetd owns session creation.

Relevant API confirmed locally:

```c
int pam_start(const char *service_name, const char *user,
              const struct pam_conv *pam_conversation,
              pam_handle_t **pamh);

int pam_authenticate(pam_handle_t *pamh, int flags);
int pam_acct_mgmt(pam_handle_t *pamh, int flags);
int pam_end(pam_handle_t *pamh, int pam_status);
```

The conversation callback can receive multiple messages. Linux-PAM message styles include:

- `PAM_PROMPT_ECHO_OFF` - secret prompt, usually password.
- `PAM_PROMPT_ECHO_ON` - visible prompt, such as username or OTP.
- `PAM_ERROR_MSG` - display an error; no response expected.
- `PAM_TEXT_INFO` - display informational text; no response expected.

Use a parent-child protocol that can represent those styles directly:

```text
child -> parent: prompt { id, style, message }
parent -> child: response { id, text | null }
child -> parent: result { ok, pamStatus, message? }
```

`PAM_ERROR_MSG` and `PAM_TEXT_INFO` should be surfaced to the UI but should not require a
secret response. For compatibility with PAM modules that batch messages, the child protocol
should permit a batch of prompts, even if the first implementation replies one at a time.

### Process model

Recommended flow:

1. Parent creates two pipes (or a socketpair) and forks.
2. Child closes unrelated fds, starts PAM, and runs the blocking PAM calls.
3. Child's conversation callback writes prompt frames and blocks waiting for response frames.
4. Parent watches child fd(s) through GLib IO watches and routes prompts/results over the
   typed IPC bus.
5. Parent kills/times out the child on cancellation or broken UI conversation.
6. Parent reaps the child and treats crash/EOF/protocol error as authentication failure.

Use fork-per-attempt unless profiling proves it is too slow. It gives fresh process memory,
simple cancellation, and fewer lingering secret lifetime problems.

### Service name

Do not hard-code `login`. Add a config value with a conservative default such as
`zig-shell-lock`, then document the expected `/etc/pam.d/zig-shell-lock` file. Falling back
to a distro service like `login` or `system-auth` may be useful during development, but it is
not portable enough to be the design.

For an unlock flow, call:

```text
pam_start(service, user, conv, &pamh)
pam_authenticate(pamh, 0)
pam_acct_mgmt(pamh, 0)
pam_end(pamh, status)
```

`pam_setcred()` and `pam_open_session()` are login/session-management calls. They are more
relevant to greetd or a direct login manager than to unlocking an existing session.

### Secret handling notes

- Never log prompt responses.
- Redact `auth.respond`, `greetd.respond`, and polkit response payloads in any IPC tracing.
- Allocate response buffers only for the duration needed to write to the child.
- Zero response buffers in Zig and C before freeing where possible.
- In C, if returning a response through PAM's `struct pam_response`, remember that Linux-PAM
  expects the response allocation to be free-able by PAM. Do not point `resp` at stack memory
  or static storage.
- Set close-on-exec on parent-side fds and close unrelated inherited fds in the child.
- Add a timeout for a stuck child conversation and cancel path from UI/session-lock teardown.

---

## 3. Polkit agent (M09-T02)

**Verdict: implement a small C GObject adapter and keep Zig as the policy/IPC owner.**

The polkit agent API is GObject-heavy. The public header confirms that an authentication
agent implements `PolkitAgentListener` vfuncs:

```c
void (*initiate_authentication)(PolkitAgentListener *listener,
                                const gchar *action_id,
                                const gchar *message,
                                const gchar *icon_name,
                                PolkitDetails *details,
                                const gchar *cookie,
                                GList *identities,
                                GCancellable *cancellable,
                                GAsyncReadyCallback callback,
                                gpointer user_data);

gboolean (*initiate_authentication_finish)(PolkitAgentListener *listener,
                                           GAsyncResult *res,
                                           GError **error);
```

Registration API confirmed locally:

```c
gpointer polkit_agent_listener_register(PolkitAgentListener *listener,
                                        PolkitAgentRegisterFlags flags,
                                        PolkitSubject *subject,
                                        const gchar *object_path,
                                        GCancellable *cancellable,
                                        GError **error);

void polkit_agent_listener_unregister(gpointer registration_handle);
```

The current-session subject can be created from the shell process:

```c
PolkitSubject *polkit_unix_session_new_for_process_sync(gint pid,
                                                        GCancellable *cancellable,
                                                        GError **error);
```

`PolkitAgentSession` is the per-identity interactive auth object:

```c
PolkitAgentSession *polkit_agent_session_new(PolkitIdentity *identity,
                                             const gchar *cookie);
void polkit_agent_session_initiate(PolkitAgentSession *session);
void polkit_agent_session_response(PolkitAgentSession *session,
                                   const gchar *response);
void polkit_agent_session_cancel(PolkitAgentSession *session);
```

### Expected event flow

1. At startup, create a `PolkitSubject` for the current Unix session.
2. Register one `PolkitAgentListener` with that subject and an object path.
3. On `initiate_authentication`, publish an IPC request with:
   - `requestId`
   - `actionId`
   - human message
   - icon name, if useful
   - selected/supported identities, serialized with `polkit_identity_to_string()`
   - details key/value pairs from `PolkitDetails`
4. Pick an identity and create `PolkitAgentSession(identity, cookie)`.
5. Connect session signals in C and forward them into Zig:
   - `request` -> UI prompt, with echo flag
   - `show-info` -> UI info message
   - `show-error` -> UI error message
   - `completed` -> finish the async listener result
6. On UI response, call `polkit_agent_session_response()`.
7. On cancellation, call `polkit_agent_session_cancel()` and complete the listener request
   with an error.

The session signals are not visible in the public C header, but are the documented usage of
`PolkitAgentSession` and match existing agent implementations. Confirm signal callback
signatures against upstream gtk-doc or source at implementation time before writing the C
adapter.

### Split with M09-T01

Do not route polkit through the M09 PAM helper directly at first. Polkit's own session object
already talks to the authority and performs the authentication dance. Reuse M09-T01's secret
discipline and IPC redaction, not its child process. If implementation reveals a specific
PAM prompt that must be shared, document it then.

### Concurrency

Polkit can issue overlapping requests. Recommended first behavior:

- Maintain a small queue in Zig.
- Allow only one active `PolkitAgentSession` at a time unless real-world testing proves
  parallel sessions are needed.
- Publish queued state so the UI does not show two password dialogs over each other.
- Make cancellation idempotent; a completed/cancelled session should ignore late UI replies.

### Build notes

Installed `pkg-config` metadata provides:

```sh
pkg-config --cflags --libs polkit-agent-1 polkit-gobject-1
```

Current output includes `-lpolkit-agent-1 -lpolkit-gobject-1 -lgio-2.0 -lgobject-2.0
-lglib-2.0`. Add those dependencies in `build.zig` only when the polkit C adapter lands.

---

## 4. greetd greeter client (M09-T03)

**Verdict: pure Zig socket/framing is enough; keep it as a distinct runtime mode.**

Context7 did not have the greetd daemon docs indexed directly, but `tuigreet`'s
`greetd_ipc` usage confirms the expected request/response names:

- Requests:
  - `CreateSession { username }`
  - `PostAuthMessageResponse { response: ?string }`
  - `StartSession { cmd: []string, env: []string }`
  - `CancelSession`
- Responses:
  - `AuthMessage { auth_message_type, auth_message }`
  - `Success`
  - `Error { error_type, description }`

Auth message types are represented by greeter clients as:

- `Secret` - password-style prompt
- `Visible` - visible input prompt
- `Info` - informational message; respond with `null` or no user text
- `Error` - error message; usually surface and continue/retry

Error types include at least `AuthError` in greeter implementations. The implementation
should preserve unknown error strings/types rather than collapsing them all into a boolean.

### Wire format

The task notes say greetd uses:

```text
u32 little-endian byte length
JSON payload
```

Keep this in pure Zig:

```text
read exactly 4 bytes
decode little-endian u32 length
reject unreasonable length
read exactly length bytes
parse JSON response
```

Then the reverse for writes. This framing/parser should be unit-tested as a pure module,
including partial reads, oversized frames, malformed JSON, and little-endian round trips.

### Deployment mode

The greeter runs in a different environment from the normal in-session shell:

- `GREETD_SOCK` points at the Unix socket.
- There may be no existing user session bus.
- The compositor may be launched specifically to host the greeter UI.
- Config should support a greeter profile with a minimal UI bundle.

Lean one binary with a `--greeter` mode, as the task says, but keep the service state and
channels distinct from in-session auth. A normal running shell should not accidentally try to
consume `GREETD_SOCK`.

### Session command

For Hyprland, `StartSession` should send an argv-style command list, not a shell string. The
UI/config can select from parsed `.desktop` files later, but the first slice can use static
config:

```yaml
greeter:
  session:
    cmd: ["Hyprland"]
    env:
      - "XDG_SESSION_TYPE=wayland"
```

Do not put passwords or auth responses into `env`.

---

## 5. IPC/channel recommendations

The IPC layer should keep auth conversations explicit and ephemeral.

Suggested PAM/lock commands and events:

```text
auth.begin { service?, user? } -> { conversationId }
auth.prompt { conversationId, promptId, style, message }
auth.respond { conversationId, promptId, response }
auth.cancel { conversationId }
auth.result { conversationId, ok, reason? }
```

Suggested polkit events/commands:

```text
polkit.request { requestId, actionId, message, iconName?, identities, details }
polkit.prompt { requestId, promptId, echo, message }
polkit.respond { requestId, promptId, response }
polkit.cancel { requestId }
polkit.completed { requestId, ok, reason? }
```

Suggested greetd events/commands:

```text
greetd.state { phase, username?, message? }
greetd.authenticate { username }
greetd.respond { response? }
greetd.start { cmd, env }
greetd.cancel {}
```

Important schema rule: secret-bearing command payloads should be marked non-recordable in the
schema/codegen once that concept exists. Until then, redact by channel/command name in the
broker logger.

---

## 6. Testing plan

Pure tests:

- PAM child protocol frame codec.
- Auth state reducer: begin, prompt, response, result, cancel, child crash.
- Secret redaction in broker logging.
- greetd length-prefix framing, partial reads, malformed JSON, unknown response variants.
- Polkit queue/reducer behavior without mocking GObject internals.

Manual/integration tests:

- Lock screen unlock against a real `/etc/pam.d/zig-shell-lock` service.
- Wrong password fails without hanging; retry works.
- Child crash/kill is surfaced as failure and reaped.
- `pkexec true` or another harmless privileged action triggers the agent.
- Polkit cancellation from closing the prompt does not leave a stuck request.
- In a VM or spare TTY, greetd greeter mode authenticates and starts Hyprland.

Do not add mock-heavy unit tests for GTK/GObject/PAM glue. Keep the pure logic covered and
verify the real subsystem path manually or with targeted integration harnesses.

---

## 7. Open risks and follow-ups

- Confirm exact `PolkitAgentSession` signal callback signatures against upstream docs/source
  during M09-T02 implementation.
- Confirm greetd's canonical protocol documentation/source before coding the Zig message
  enum; Context7 only exposed implementation-reference notes, not the daemon spec itself.
- Decide the default PAM service file name and document package/install steps.
- Add a project-wide secret-redaction mechanism to the IPC broker before exposing M09 commands
  in debug logs.
- Schedule a security review for the complete milestone before marking M09 done.
