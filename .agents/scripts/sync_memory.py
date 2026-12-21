#!/usr/bin/env python3
"""Sync a coding-agent conversation transcript into <workspace>/.agents/memory/.

Designed to work across coding agents:
- Antigravity workspace Stop hook (.agents/hooks.json):
    python3 ./scripts/sync_memory.py --format antigravity
- Other hook runners (Claude Code, Codex, etc.) sending JSON on stdin with
  `transcript_path` / `session_id` / `cwd`:
    python3 .agents/scripts/sync_memory.py
- Manual CLI usage:
    python3 .agents/scripts/sync_memory.py --transcript <path> --id <id>
"""

from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys
from datetime import datetime, timezone

_USER_REQ_RE = re.compile(r"<USER_REQUEST>\s*(.*?)\s*</USER_REQUEST>", re.S)
_XML_BLOCK_RE = re.compile(
    r"<(?:ADDITIONAL_METADATA|USER_SETTINGS_CHANGE|SYSTEM_MESSAGE)>.*?"
    r"</(?:ADDITIONAL_METADATA|USER_SETTINGS_CHANGE|SYSTEM_MESSAGE)>",
    re.S,
)
_COMPACTION_PREAMBLE_RE = re.compile(
    r"^# Resuming from a compaction\s+You are continuing work on the task "
    r"described above.*?(\n# |\Z)",
    re.S,
)
_SAFE_ID_RE = re.compile(r"[^A-Za-z0-9._-]+")
_SECRET_RES = (
    (re.compile(r"sk-[A-Za-z0-9_-]{20,}"), "[REDACTED_KEY]"),
    (re.compile(r"ghp_[A-Za-z0-9]{20,}"), "[REDACTED_GH_TOKEN]"),
    (re.compile(r"AIza[A-Za-z0-9_-]{20,}"), "[REDACTED_GOOGLE_KEY]"),
    (
        re.compile(
            r"-----BEGIN [A-Z ]+PRIVATE KEY-----.*?"
            r"-----END [A-Z ]+PRIVATE KEY-----",
            re.S,
        ),
        "[REDACTED_PRIVATE_KEY]",
    ),
    (
        re.compile(r"(FIREBASE_TOKEN\s*=\s*)\S+"),
        r"\1[REDACTED_TOKEN]",
    ),
)

_MAX_REQUEST_PREVIEW = 240
_MAX_REPLY_CHARS = 4000
_MAX_CHECKPOINT_CHARS = 6000


def _redact(text: str) -> str:
    for pattern, replacement in _SECRET_RES:
        text = pattern.sub(replacement, text)
    return text


def _clean_user_text(raw: str) -> str:
    match = _USER_REQ_RE.search(raw)
    if match:
        return match.group(1).strip()
    return _XML_BLOCK_RE.sub("", raw).strip()


def _extract_content_text(content: object) -> str:
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts: list[str] = []
        for item in content:
            if isinstance(item, str):
                parts.append(item)
            elif isinstance(item, dict) and item.get("type") in (
                "text",
                "input_text",
                "output_text",
            ):
                txt = item.get("text")
                if isinstance(txt, str):
                    parts.append(txt)
        return "\n".join(parts)
    return ""


def _parse_transcript(path: pathlib.Path) -> dict[str, object]:
    # Prefer sibling transcript_full.jsonl when Antigravity passes transcript.jsonl.
    full_sibling = path.with_name("transcript_full.jsonl")
    source = full_sibling if path.name == "transcript.jsonl" and full_sibling.exists() else path

    user_requests: list[tuple[str, str]] = []
    last_assistant = ("", "")
    last_checkpoint = ("", "")
    assistant_count = 0
    first_ts = ""
    last_ts = ""

    with source.open(encoding="utf-8", errors="replace") as handle:
        for raw_line in handle:
            line = raw_line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except json.JSONDecodeError:
                continue
            if not isinstance(obj, dict):
                continue

            ts = str(obj.get("created_at") or obj.get("timestamp") or "")
            if ts:
                if not first_ts:
                    first_ts = ts
                last_ts = ts

            entry_type = str(obj.get("type") or "")
            role = str(obj.get("role") or "")
            message = obj.get("message")
            if not role and isinstance(message, dict):
                role = str(message.get("role") or "")

            # Antigravity format
            if entry_type == "USER_INPUT":
                text = _clean_user_text(_extract_content_text(obj.get("content")))
                if text:
                    user_requests.append((ts, _redact(text)))
                continue
            if entry_type == "PLANNER_RESPONSE":
                text = _extract_content_text(obj.get("content")).strip()
                if text:
                    assistant_count += 1
                    last_assistant = (ts, _redact(text))
                continue
            if entry_type == "CHECKPOINT":
                text = _extract_content_text(obj.get("content")).strip()
                if text:
                    cleaned = _COMPACTION_PREAMBLE_RE.sub(r"\1", text, count=1).strip()
                    last_checkpoint = (ts, _redact(cleaned))
                continue

            # Generic / Claude Code / Codex-style JSONL format
            payload = (
                message.get("content")
                if isinstance(message, dict) and "content" in message
                else obj.get("content")
            )
            if entry_type == "user" or role == "user":
                text = _clean_user_text(_extract_content_text(payload))
                if text:
                    user_requests.append((ts, _redact(text)))
            elif entry_type == "assistant" or role == "assistant":
                text = _extract_content_text(payload).strip()
                if text:
                    assistant_count += 1
                    last_assistant = (ts, _redact(text))

    return {
        "source": str(source),
        "user_requests": user_requests,
        "assistant_count": assistant_count,
        "last_assistant": last_assistant,
        "last_checkpoint": last_checkpoint,
        "first_ts": first_ts,
        "last_ts": last_ts,
    }


def _one_line(text: str, limit: int = _MAX_REQUEST_PREVIEW) -> str:
    collapsed = " ".join(text.split())
    if len(collapsed) <= limit:
        return collapsed
    return collapsed[: limit - 1].rstrip() + "…"


def _truncate(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    return text[:limit].rstrip() + "\n\n… *(truncated)*"


def _write_conversation_summary(
    memory_dir: pathlib.Path,
    conv_id: str,
    agent_label: str,
    parsed: dict[str, object],
) -> pathlib.Path:
    conv_dir = memory_dir / "conversations"
    conv_dir.mkdir(parents=True, exist_ok=True)

    safe_id = _SAFE_ID_RE.sub("_", conv_id).strip("._") or "session"
    out_file = conv_dir / f"{safe_id}.md"

    user_requests: list[tuple[str, str]] = parsed["user_requests"]  # type: ignore[assignment]
    assistant_count: int = parsed["assistant_count"]  # type: ignore[assignment]
    last_assistant: tuple[str, str] = parsed["last_assistant"]  # type: ignore[assignment]
    last_checkpoint: tuple[str, str] = parsed["last_checkpoint"]  # type: ignore[assignment]
    first_ts: str = parsed["first_ts"]  # type: ignore[assignment]
    last_ts: str = parsed["last_ts"]  # type: ignore[assignment]
    updated_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    first_date = first_ts[:10] if first_ts else updated_at[:10]
    last_date = last_ts[:10] if last_ts else updated_at[:10]
    title_date = first_date if first_date == last_date else f"{first_date}..{last_date}"

    lines = [
        f"# Conversation `{conv_id}`",
        "",
        f"- **Agent:** {agent_label}",
        f"- **Dates (UTC):** {title_date}",
        f"- **Last synced (UTC):** {updated_at}",
        f"- **Messages:** {len(user_requests)} user, {assistant_count} assistant",
        f"- **Source:** `{parsed['source']}`",
        "",
        "## User Requests",
        "",
    ]

    if user_requests:
        for idx, (ts, text) in enumerate(user_requests, 1):
            suffix = f" (`{ts[:10]}`)" if ts else ""
            lines.append(f"{idx}. {_one_line(text)}{suffix}")
    else:
        lines.append("_No user messages recorded._")

    if last_assistant[1]:
        heading = (
            f"## Latest Assistant Reply (`{last_assistant[0]}`)"
            if last_assistant[0]
            else "## Latest Assistant Reply"
        )
        lines.extend(["", heading, "", _truncate(last_assistant[1], _MAX_REPLY_CHARS)])

    if last_checkpoint[1]:
        heading = (
            f"## Latest Checkpoint Summary (`{last_checkpoint[0]}`)"
            if last_checkpoint[0]
            else "## Latest Checkpoint Summary"
        )
        lines.extend(
            ["", heading, "", _truncate(last_checkpoint[1], _MAX_CHECKPOINT_CHARS)]
        )

    out_file.write_text("\n".join(lines).rstrip() + "\n", encoding="utf-8")
    _write_index(conv_dir)
    return out_file


def _write_index(conv_dir: pathlib.Path) -> None:
    rows: list[tuple[str, str, str, str, str]] = []
    for path in sorted(conv_dir.glob("*.md")):
        if path.name == "README.md":
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        header = path.stem
        agent = "unknown"
        dates = ""
        synced = ""
        counts = ""
        for line in text.splitlines()[:10]:
            if line.startswith("# Conversation `"):
                header = line.removeprefix("# Conversation `").rstrip("`")
            elif line.startswith("- **Agent:** "):
                agent = line.removeprefix("- **Agent:** ").strip()
            elif line.startswith("- **Dates (UTC):** "):
                dates = line.removeprefix("- **Dates (UTC):** ").strip()
            elif line.startswith("- **Last synced (UTC):** "):
                synced = line.removeprefix("- **Last synced (UTC):** ").strip()
            elif line.startswith("- **Messages:** "):
                counts = line.removeprefix("- **Messages:** ").strip()
        rows.append((synced, header, agent, dates, counts))

    rows.sort(key=lambda item: (item[0], item[1]), reverse=True)
    lines = [
        "# Synced Conversation Summaries",
        "",
        "Auto-generated by `.agents/scripts/sync_memory.py`.",
        "",
        "| Last Synced (UTC) | Conversation | Agent | Dates | Messages |",
        "| --- | --- | --- | --- | --- |",
    ]
    for synced, header, agent, dates, counts in rows:
        safe = _SAFE_ID_RE.sub("_", header).strip("._") or "session"
        lines.append(
            f"| {synced} | [`{header}`](./{safe}.md) | {agent} | {dates} | {counts} |"
        )
    (conv_dir / "README.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def _read_stdin_payload() -> dict[str, object]:
    if sys.stdin is None or sys.stdin.isatty():
        return {}
    raw = sys.stdin.read().strip()
    if not raw:
        return {}
    try:
        data = json.loads(raw)
    except json.JSONDecodeError:
        return {}
    return data if isinstance(data, dict) else {}


def _detect_workspace(payload: dict[str, object], explicit: str | None) -> pathlib.Path:
    if explicit:
        return pathlib.Path(explicit).expanduser().resolve()
    ws_paths = payload.get("workspacePaths")
    if isinstance(ws_paths, list) and ws_paths and isinstance(ws_paths[0], str):
        return pathlib.Path(ws_paths[0]).expanduser().resolve()
    cwd = payload.get("cwd")
    if isinstance(cwd, str) and cwd:
        return pathlib.Path(cwd).expanduser().resolve()
    # Fallback: script lives at <workspace>/.agents/scripts/sync_memory.py
    return pathlib.Path(__file__).resolve().parents[2]


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Sync conversation summary to .agents/memory/."
    )
    parser.add_argument("--transcript", help="Path to transcript JSONL file.")
    parser.add_argument("--id", dest="conv_id", help="Conversation or session ID.")
    parser.add_argument("--workspace", help="Project root directory.")
    parser.add_argument("--agent", help="Agent name recorded in summary.")
    parser.add_argument(
        "--format",
        choices=("generic", "antigravity"),
        default="generic",
        help="Hook output format on stdout.",
    )
    args = parser.parse_args()

    try:
        payload = _read_stdin_payload()
        transcript_arg = (
            args.transcript
            or payload.get("transcriptPath")
            or payload.get("transcript_path")
        )
        conv_id = str(
            args.conv_id
            or payload.get("conversationId")
            or payload.get("session_id")
            or ""
        ).strip()
        continuation_active = bool(payload.get("continuationActive", False))
        termination_reason = str(payload.get("terminationReason") or "")

        if continuation_active or (
            termination_reason and termination_reason != "NO_TOOL_CALL"
        ):
            return _finish(args.format)

        if not isinstance(transcript_arg, str) or not transcript_arg:
            return _finish(args.format)

        transcript_path = pathlib.Path(transcript_arg).expanduser()
        if not transcript_path.is_file():
            return _finish(args.format)

        if not conv_id:
            if (
                transcript_path.parent.name == "logs"
                and transcript_path.parent.parent.name == ".system_generated"
            ):
                conv_id = transcript_path.parent.parent.parent.name or "session"
            else:
                conv_id = transcript_path.stem or "session"

        agent_label = args.agent or (
            "antigravity"
            if args.format == "antigravity" or "transcriptPath" in payload
            else "coding-agent"
        )
        workspace = _detect_workspace(payload, args.workspace)
        parsed = _parse_transcript(transcript_path)
        if parsed["user_requests"] or parsed["last_assistant"][1]:  # type: ignore[index]
            _write_conversation_summary(
                workspace / ".agents" / "memory", conv_id, agent_label, parsed
            )
    except Exception:
        # Never block or crash an agent turn on summary sync errors.
        pass

    return _finish(args.format)


def _finish(fmt: str) -> int:
    if fmt == "antigravity":
        sys.stdout.write('{"decision": "stop"}\n')
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
