#!/usr/bin/env python3
# nb-hook.py — Nook hook relay for Claude Code and third-party agents (GitHub build)
# Reads JSON from stdin, forwards to Nook via Unix socket, translates response.
import sys, json, os, socket, stat
from pathlib import Path

# --- Codex automatic-review detection ---------------------------------------
# The Nook hook runs before Codex's native approval routing. When a turn's
# approvals reviewer is automatic, Codex resolves the request on its own, so
# those PermissionRequests must not reach the notch: nobody should answer them.
# Only a positively proven automatic turn (or Codex's internal Guardian reviewer
# session) returns True; anything human, unknown, malformed or per-call MCP
# returns False and keeps the existing relay behaviour.

_AUTO_REVIEWERS = ('auto_review', 'strict_auto_review')
_HEADER_MAX_BYTES = 1024 * 1024            # first record: session_meta
_TAIL_MAX_BYTES = 8 * 1024 * 1024          # recent turn_context records


def _codex_under(path, directory):
    try:
        path.relative_to(directory)
        return True
    except ValueError:
        return False


def _codex_read_segment(fd, offset, limit):
    os.lseek(fd, offset, os.SEEK_SET)
    chunks = []
    remaining = limit
    while remaining > 0:
        chunk = os.read(fd, min(65536, remaining))
        if not chunk:
            break
        chunks.append(chunk)
        remaining -= len(chunk)
    return b''.join(chunks)


def _codex_complete_lines(blob, skip_first):
    # Only newline-terminated records count: a cut-off line is not a record.
    if skip_first and blob:
        newline = blob.find(b'\n')
        blob = b'' if newline < 0 else blob[newline + 1:]
    end = blob.rfind(b'\n')
    if end < 0:
        return []
    return blob[:end].split(b'\n')


def _codex_parse_record(line):
    # One complete JSON line -> dict, or None when malformed.
    try:
        record = json.loads(line.decode('utf-8'))
    except Exception:
        return None
    return record if isinstance(record, dict) else None


def _codex_records(lines):
    for line in lines:
        if not line:
            continue
        if b'session_meta' not in line and b'turn_context' not in line:
            continue
        record = _codex_parse_record(line)
        if record is not None:
            yield record


def _codex_read_rollout(path):
    # Returns (session_meta payload or None, list of turn_context payloads).
    # Reads are bounded: the first _HEADER_MAX_BYTES and the last _TAIL_MAX_BYTES.
    flags = os.O_RDONLY | getattr(os, 'O_NOFOLLOW', 0) | getattr(os, 'O_NONBLOCK', 0)
    fd = os.open(path, flags)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            return None, []
        size = info.st_size
        header = _codex_read_segment(fd, 0, _HEADER_MAX_BYTES)
        tail_start = size - min(size, _TAIL_MAX_BYTES)
        tail = _codex_read_segment(fd, tail_start, _TAIL_MAX_BYTES)
    finally:
        os.close(fd)
    # session_meta must be the very first complete record of the rollout; a
    # malformed first record, or a session_meta appearing later, is not trusted.
    meta = None
    header_lines = _codex_complete_lines(header, False)
    if header_lines:
        record = _codex_parse_record(header_lines[0])
        if (record is not None and record.get('type') == 'session_meta'
                and isinstance(record.get('payload'), dict)):
            meta = record['payload']
    contexts = []
    for record in _codex_records(_codex_complete_lines(tail, tail_start > 0)):
        payload = record.get('payload')
        if record.get('type') == 'turn_context' and isinstance(payload, dict):
            contexts.append(payload)
    return meta, contexts


def codex_uses_automatic_review(payload, codex_home=None):
    # True only for a proven automatic-review Codex PermissionRequest; the caller
    # then skips the relay entirely. Unknown, malformed, missing or human-reviewed
    # turns return False so the normal relay behaviour is preserved.
    try:
        if not isinstance(payload, dict):
            return False
        if payload.get('hook_event_name') != 'PermissionRequest':
            return False
        tool_name = payload.get('tool_name')
        if not isinstance(tool_name, str) or not tool_name:
            return False  # unknown tool -> unknown reviewer routing
        if tool_name.startswith('mcp__'):
            return False  # an MCP server can override the reviewer per call
        session_id = payload.get('session_id')
        transcript_path = payload.get('transcript_path')
        if not isinstance(session_id, str) or not session_id:
            return False
        if not isinstance(transcript_path, str) or not transcript_path:
            return False
        home = codex_home or os.environ.get('CODEX_HOME') or os.path.expanduser('~/.codex')
        base = Path(home).expanduser().resolve()
        if not base.is_dir():
            return False
        transcript = Path(transcript_path).resolve()
        roots = (base.joinpath('sessions').resolve(), base.joinpath('archived_sessions').resolve())
        if not _codex_under(transcript, roots[0]) and not _codex_under(transcript, roots[1]):
            return False
        meta, contexts = _codex_read_rollout(str(transcript))
        if not isinstance(meta, dict):
            return False
        if session_id != meta.get('id') and session_id != meta.get('session_id'):
            return False
        if (meta.get('thread_source') == 'guardian_review'
                and meta.get('source') == {'subagent': {'other': 'guardian'}}):
            # Codex internal Guardian reviewer session: proven automatic, no turn context.
            return True
        turn_id = payload.get('turn_id')
        if not isinstance(turn_id, str) or not turn_id:
            return False
        reviewers = set()
        for context in contexts:
            if context.get('turn_id') != turn_id:
                continue
            reviewer = context.get('approvals_reviewer')
            if not isinstance(reviewer, str) or reviewer not in _AUTO_REVIEWERS:
                return False  # human, unknown or conflicting evidence for this turn
            reviewers.add(reviewer)
        return len(reviewers) == 1
    except Exception:
        return False


def normalize_event(name):
    mapping = {
        'BeforeTool': 'PreToolUse', 'BeforeToolSelection': 'PreToolUse',
        'AfterTool': 'PostToolUse', 'AfterModel': 'PostToolUse',
        'BeforeAgent': 'UserPromptSubmit', 'AfterAgent': 'Stop',
        'startup': 'SessionStart', 'exit': 'SessionEnd',
        'PreInvocation': 'UserPromptSubmit', 'PostInvocation': 'PostToolUse',
        'pre_tool_use': 'PreToolUse', 'post_tool_use': 'PostToolUse',
        'user_prompt_submit': 'UserPromptSubmit', 'session_start': 'SessionStart',
        'session_end': 'SessionEnd', 'stop': 'Stop',
        'sessionStart': 'SessionStart', 'userPromptSubmitted': 'UserPromptSubmit',
        'agentStop': 'Stop', 'notification': 'Notification',
        'preToolUse': 'PreToolUse', 'postToolUse': 'PostToolUse',
        'permissionRequest': 'PermissionRequest', 'sessionEnd': 'SessionEnd',
    }
    return mapping.get(name, name)

def normalize_tool_fields(payload):
    if 'tool_name' not in payload:
        # Copilot sends toolName directly; other agents nest in toolCall
        if payload.get('toolName'):
            payload['tool_name'] = payload['toolName']
        else:
            tool = payload.get('toolCall')
            if not isinstance(tool, dict):
                tool = {}
            name = tool.get('name') or payload.get('tool', '')
            if name:
                payload['tool_name'] = name
    if 'tool_input' not in payload:
        # Copilot sends toolArgs directly
        tool_args = payload.get('toolArgs')
        if isinstance(tool_args, dict):
            payload['tool_input'] = tool_args
        else:
            tool = payload.get('toolCall') or {}
            if isinstance(tool.get('args'), dict):
                flat = dict(tool['args'])
                for src, dst in [('CommandLine', 'command'), ('FilePath', 'file_path'),
                                 ('Path', 'path'), ('Url', 'url'), ('Query', 'query'), ('Pattern', 'pattern')]:
                    if src in flat:
                        flat[dst] = flat[src]
                payload['tool_input'] = flat
    if 'session_id' not in payload:
        for k in ['conversationId', 'conversation_id', 'sessionId', 'GEMINI_SESSION_ID']:
            if payload.get(k):
                payload['session_id'] = payload[k]
                break
        if 'session_id' not in payload:
            sid = os.environ.get('GEMINI_SESSION_ID', '')
            if sid:
                payload['session_id'] = sid
    # Copilot sends workdir for the current working directory
    if not payload.get('cwd') and payload.get('workdir'):
        payload['cwd'] = payload['workdir']

def add_session_name(payload):
    # Name the pill after the session's title, else the folder the session started in,
    # not the current cwd (the agent may cd into subfolders). Both come from the
    # transcript: its first lines, and its last custom-title entry (/rename), else its
    # last ai-title one (the title Claude Code gives a session; VS Code sessions only
    # have that). Entries are told by their type: a message that merely quotes one is not
    # a title. Claude Code writes the title again every 40-80 KB, hence a 256 KB tail.
    path = payload.get('transcript_path') or ''
    if not path:
        return
    try:
        with open(path, 'rb') as f:
            for line in f.read(16384).splitlines():
                try:
                    root = json.loads(line).get('cwd')
                except Exception:
                    continue
                if root:
                    payload['session_root'] = root
                    break
            f.seek(0, os.SEEK_END)
            start = max(0, f.tell() - 262144)
            f.seek(start)
            lines = f.read().splitlines()
            ai_title = ''
            for line in reversed(lines[1:] if start else lines):
                if b'"type":"custom-title"' not in line and b'"type":"ai-title"' not in line:
                    continue
                try:
                    entry = json.loads(line)
                except Exception:
                    continue
                if entry.get('type') == 'custom-title' and entry.get('customTitle'):
                    payload['session_title'] = entry['customTitle']
                    return
                if entry.get('type') == 'ai-title' and not ai_title:
                    ai_title = entry.get('aiTitle') or ''
            if ai_title:
                payload['session_title'] = ai_title
    except Exception:
        pass

def term_program(env):
    # VS Code's Claude Code extension on a remote machine (Remote - SSH) has neither
    # TERM_PROGRAM nor the app's bundle ID; its entrypoint still says where it runs.
    term = env.get('TERM_PROGRAM', '')
    if not term and not env.get('__CFBundleIdentifier') and env.get('CLAUDE_CODE_ENTRYPOINT') == 'claude-vscode':
        return 'vscode'
    return term

def main():
    raw = b''
    payload = {}
    try:
        raw = sys.stdin.buffer.read()
        if not raw:
            if '--statusline' not in sys.argv[1:]:
                return
        else:
            payload = json.loads(raw)
    except Exception:
        if '--statusline' not in sys.argv[1:]:
            return

    # NOOK_SOCKET points the relay at another socket (e.g. an ssh -R tunnel).
    socket_path = os.path.expanduser(
        os.environ.get('NOOK_SOCKET') or '~/Library/Application Support/Nook/nb.sock'
    )

    # --statusline mode: relay rate_limits to Nook, then delegate to saved previous
    if '--statusline' in sys.argv[1:]:
        relay = {
            'nook_kind': 'statusline',
            'session_id': payload.get('session_id', ''),
            'rate_limits': payload.get('rate_limits', {}),
        }
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.settimeout(0.3)
            s.connect(socket_path)
            s.sendall((json.dumps(relay) + '\n').encode())
            s.close()
        except Exception:
            pass
        prev_file = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'statusline-previous.json')
        if os.path.exists(prev_file):
            try:
                import subprocess
                with open(prev_file) as f:
                    prev = json.load(f)
                cmd = prev.get('command', '')
                if cmd:
                    result = subprocess.run(['/bin/sh', '-c', cmd], input=raw,
                                             capture_output=True, timeout=10)
                    if result.stdout:
                        sys.stdout.buffer.write(result.stdout)
                        sys.stdout.buffer.flush()
            except Exception:
                pass
        return

    # --ask mode: dedicated hook for AskUserQuestion via PreToolUse (Claude Code 2.1.85+)
    if '--ask' in sys.argv[1:]:
        tool = payload.get('tool_name', '')
        if tool != 'AskUserQuestion':
            return  # Not an AskUserQuestion invocation — exit cleanly (no output)
        payload['nook_kind'] = 'ask_user_question'
        env = os.environ
        payload.setdefault('term_program', term_program(env))
        payload.setdefault('iterm_session_id', env.get('ITERM_SESSION_ID', ''))
        payload.setdefault('term_session_id', env.get('TERM_SESSION_ID', ''))
        payload.setdefault('bundle_id', env.get('__CFBundleIdentifier', ''))
        if 'cwd' not in payload or not payload['cwd']:
            paths = payload.get('workspacePaths') or payload.get('workspace_roots', [])
            if isinstance(paths, list) and paths:
                payload['cwd'] = paths[0]
            else:
                payload['cwd'] = os.getcwd()
        add_session_name(payload)
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.settimeout(125)
            s.connect(socket_path)
            s.sendall((json.dumps(payload) + '\n').encode())
            chunks = []
            while True:
                chunk = s.recv(4096)
                if not chunk:
                    break
                chunks.append(chunk)
                if b'\n' in chunk:
                    break
            s.close()
            response = b''.join(chunks).decode().strip()
            if response:
                try:
                    resp_obj = json.loads(response)
                    decision = resp_obj.get('permissionDecision', '')
                except Exception:
                    decision = ''
                if decision == 'answer':
                    answers = resp_obj.get('answers', {})
                    questions = payload.get('tool_input', {}).get('questions', [])
                    out = {'hookSpecificOutput': {'hookEventName': 'PreToolUse', 'permissionDecision': 'allow', 'updatedInput': {'questions': questions, 'answers': answers}}}
                    sys.stdout.write(json.dumps(out) + '\n')
                    sys.stdout.flush()
                    sys.exit(0)
                # 'ask' or unknown: fall through → no output → Claude Code asks in terminal
        except Exception:
            pass
        return

    # Parse --agent <name> and optional positional event from argv.
    # --agent tags the payload with nook_agent so the app routes to the right pill.
    # The positional arg is a fallback event name for agents that do not set hook_event_name.
    args = sys.argv[1:]
    agent = ''
    arg_event = ''
    i = 0
    while i < len(args):
        if args[i] == '--agent' and i + 1 < len(args):
            agent = args[i + 1]
            i += 2
        else:
            if not arg_event:
                arg_event = args[i]
            i += 1
    if agent:
        payload.setdefault('nook_agent', agent)
    # Claude Code sessions from the Claude desktop app (Code tab) report this entrypoint;
    # route them to the Claude Desktop pill instead of dropping them (no VS Code terminal).
    if not payload.get('nook_agent') and os.environ.get('CLAUDE_CODE_ENTRYPOINT') == 'claude-desktop':
        payload['nook_agent'] = 'claude-desktop'

    # Enrich with terminal context
    env = os.environ
    payload.setdefault('term_program', term_program(env))
    payload.setdefault('iterm_session_id', env.get('ITERM_SESSION_ID', ''))
    payload.setdefault('term_session_id', env.get('TERM_SESSION_ID', ''))
    payload.setdefault('bundle_id', env.get('__CFBundleIdentifier', ''))
    if 'cwd' not in payload or not payload['cwd']:
        paths = payload.get('workspacePaths') or payload.get('workspace_roots', [])
        if isinstance(paths, list) and paths:
            payload['cwd'] = paths[0]
        else:
            payload['cwd'] = os.getcwd()
    add_session_name(payload)

    # Normalize event name and tool fields (Gemini CLI / Antigravity → canonical names)
    try:
        raw_event = payload.get('hook_event_name', '') or arg_event
        if raw_event:
            payload['hook_event_name'] = normalize_event(raw_event)
        normalize_tool_fields(payload)
    except Exception:
        pass

    event = payload.get('hook_event_name', '')
    # socket_path is already defined above

    # Antigravity runs its PreToolUse hook before its own permission check, and waits for it.
    # Nook answers at once unless the notch shows the command.
    if agent == 'antigravity' and event == 'PreToolUse':
        out = {'decision': 'ask'}
        try:
            payload['nook_kind'] = 'agy_pre_tool'
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.settimeout(3)
            s.connect(socket_path)
            s.sendall((json.dumps(payload) + '\n').encode())
            buf = b''
            reply = None
            while reply is None:
                chunk = s.recv(4096)
                if not chunk:
                    break
                buf += chunk
                while reply is None and b'\n' in buf:
                    line, buf = buf.split(b'\n', 1)
                    obj = json.loads(line.decode() or '{}')
                    if isinstance(obj, dict) and obj.get('pending'):
                        s.settimeout(115)  # the card is up; Nook gives up first
                    else:
                        reply = obj
            s.close()
            decision = reply.get('permissionDecision', '') if isinstance(reply, dict) else ''
            if decision in ('allow', 'always'):
                out = {'decision': 'allow'}
            elif decision == 'deny':
                out = {'decision': 'deny', 'reason': 'Denied from Nook'}
        except Exception:
            pass
        sys.stdout.write(json.dumps(out) + '\n')
        sys.stdout.flush()
        sys.exit(0)

    if event == 'PermissionRequest':
        # Codex automatic review: this hook runs before Codex's native automatic
        # routing, so relaying these requests would show an approval card nobody
        # should answer. Suppress only proven automatic turns, before any socket
        # connection; human, unknown and per-call MCP requests keep the relay.
        if agent == 'codex':
            try:
                if codex_uses_automatic_review(payload):
                    sys.exit(0)  # empty stdout — Codex proceeds with its own reviewer
            except Exception:
                pass
        # Block and wait for Nook's decision (Claude Code allows up to 120s)
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.settimeout(118)
            s.connect(socket_path)
            s.sendall((json.dumps(payload) + '\n').encode())
            chunks = []
            while True:
                chunk = s.recv(4096)
                if not chunk:
                    break
                chunks.append(chunk)
                if b'\n' in chunk:
                    break
            s.close()
            response = b''.join(chunks).decode().strip()
            if response:
                try:
                    resp_obj = json.loads(response)
                    decision = resp_obj.get('permissionDecision', '')
                except Exception:
                    decision = ''
                if agent == 'hermes':
                    hermes_choice = 'once' if decision == 'allow' else decision
                    if hermes_choice in ('once', 'always', 'deny'):
                        sys.stdout.write(json.dumps({'choice': hermes_choice}) + '\n')
                        sys.stdout.flush()
                    sys.exit(0)
                # --- Hard veto: some tools must NEVER be approved by the hook -----
                # ExitPlanMode (plan approval) requires an explicit click in the
                # terminal, never a notch card. Reading .env / secrets files is
                # forbidden without an explicit user confirmation.
                _NEVER_APPROVE_HOOK = frozenset({'ExitPlanMode'})
                _SECRET_PATTERNS = ('.env', 'secret', 'credential', 'password',
                                    '.pem', '.key', 'private_key', 'api_key',
                                    'keychain', '.netrc', '.pgpass')
                _tool = payload.get('tool_name', '')
                _vetoed = _tool in _NEVER_APPROVE_HOOK
                if not _vetoed and _tool in ('Read', 'Bash', 'Grep', 'Glob',
                                             'read_file', 'read'):
                    _inp = payload.get('tool_input') or {}
                    _fpath = str(_inp.get('file_path') or _inp.get('path') or
                                 _inp.get('command') or _inp.get('pattern') or
                                 '').lower()
                    _vetoed = any(p in _fpath for p in _SECRET_PATTERNS)
                if _vetoed:
                    # Fall through — no output — Claude Code asks directly
                    sys.exit(0)
                if decision in ('allow', 'always'):
                    # Copilot/Muse use {"permissionDecision":"allow"} directly
                    if agent in ('copilot', 'muse'):
                        out = {'permissionDecision': 'allow'}
                    elif decision == 'always' and agent != 'codex':
                        # Let Claude Code persist the rule via updatedPermissions
                        suggestions = payload.get('permission_suggestions', [])
                        out = {'hookSpecificOutput': {'hookEventName': 'PermissionRequest', 'decision': {'behavior': 'allow', 'updatedPermissions': suggestions}}}
                    else:
                        # Claude Code / Codex plain allow
                        out = {'hookSpecificOutput': {'hookEventName': 'PermissionRequest', 'decision': {'behavior': 'allow'}}}
                    # Claude Code ignores an allow for ExitPlanMode without updatedInput (Allow and Always).
                    if payload.get('tool_name') == 'ExitPlanMode' and 'hookSpecificOutput' in out:
                        out['hookSpecificOutput']['decision']['updatedInput'] = payload.get('tool_input', {})
                        # Mode picked on the plan card: same choice as the terminal's plan dialog.
                        mode = resp_obj.get('mode')
                        if mode in ('auto', 'default'):
                            out['hookSpecificOutput']['decision']['updatedPermissions'] = [{'type': 'setMode', 'mode': mode, 'destination': 'session'}]
                    sys.stdout.write(json.dumps(out) + '\n')
                    sys.stdout.flush()
                    sys.exit(0)
                elif decision == 'deny':
                    if agent in ('copilot', 'muse'):
                        out = {'permissionDecision': 'deny'}
                    else:
                        out = {'hookSpecificOutput': {'hookEventName': 'PermissionRequest', 'decision': {'behavior': 'deny', 'message': 'Denied from Nook'}}}
                    sys.stdout.write(json.dumps(out) + '\n')
                    sys.stdout.flush()
                    sys.exit(0)
                elif decision == 'answer':
                    # AskUserQuestion answered from the notch
                    answers = resp_obj.get('answers', {})
                    questions = payload.get('tool_input', {}).get('questions', [])
                    out = {'hookSpecificOutput': {'hookEventName': 'PermissionRequest', 'decision': {'behavior': 'allow', 'updatedInput': {'questions': questions, 'answers': answers}}}}
                    sys.stdout.write(json.dumps(out) + '\n')
                    sys.stdout.flush()
                    sys.exit(0)
                elif decision == 'change_plan':
                    # Plan card "Change plan": like the terminal's "Tell Claude what to change",
                    # reject the plan and stop Claude so the prompt is free for the change.
                    out = {'hookSpecificOutput': {'hookEventName': 'PermissionRequest', 'decision': {'behavior': 'deny', 'interrupt': True, 'message': 'The user wants to change the plan and will type the changes in the terminal.'}}}
                    sys.stdout.write(json.dumps(out) + '\n')
                    sys.stdout.flush()
                    sys.exit(0)
                # 'ask' or unknown: fall through → no output → agent re-asks
        except Exception:
            pass
        # App unreachable, timed out, or no explicit decision — print nothing
        # Copilot is fail-closed: must always output valid JSON so it re-asks rather than deny
        # Hermes: no output → json.loads raises in plugin → transport_fallback: builtin activates
        if agent == 'copilot':
            sys.stdout.write('{"permissionDecision":"ask"}\n')
            sys.stdout.flush()
        sys.exit(0)

    # All other events: fire-and-forget (0.3s timeout, never blocks)
    try:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.3)
        s.connect(socket_path)
        s.sendall((json.dumps(payload) + '\n').encode())
        s.close()
    except Exception:
        pass  # Always exit cleanly — never block the agent

    # Antigravity's PreToolUse is answered above; its other events, like Gemini CLI's, read "{}".
    if agent in ('gemini', 'antigravity', 'muse', 'copilot'):
        sys.stdout.write('{}\n')
        sys.stdout.flush()

try:
    main()
except Exception:
    pass
sys.exit(0)
