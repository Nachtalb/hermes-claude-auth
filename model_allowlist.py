"""Model allowlist for hermes-agent: ``model.allowlist`` in config.yaml.

Hermes has no way to restrict the /model picker (upstream #16608). When
``model.allowlist`` is a non-empty list, this trims every picker row to the
listed models and rejects switches to anything else. Absent/empty = no-op.

IDs match loosely: case, a ``provider/`` prefix, and ``.`` vs ``-`` are
ignored, so ``claude-opus-5-5`` also allows ``anthropic/claude-opus-5.5``.
"""
from __future__ import annotations

import functools
import sys


def _norm(model_id: str) -> str:
    return str(model_id).strip().lower().rsplit("/", 1)[-1].replace(".", "-")


def _allowed() -> set[str]:
    # Read per call: config changes apply live and each profile uses its own.
    try:
        from hermes_cli.config import load_config
        raw = (load_config().get("model") or {}).get("allowlist") or []
    except Exception:
        return set()
    return {_norm(m) for m in raw if isinstance(m, str) and m.strip()}


def filter_rows(rows: list, allowed: set[str]) -> list:
    out = []
    for row in rows:
        seen: dict[str, str] = {}
        for m in row.get("models") or []:
            if _norm(m) in allowed:
                seen.setdefault(_norm(m), m)
        models = list(seen.values())
        if models:
            out.append({**row, "models": models, "total_models": len(models)})
    return out


def apply_patches(model_switch) -> None:
    import hermes_cli.model_switch_providers as providers

    original_list = model_switch.list_authenticated_providers
    original_switch = model_switch.switch_model

    @functools.wraps(original_list)
    def list_authenticated_providers(*args, **kwargs):
        rows = original_list(*args, **kwargs)
        allowed = _allowed()
        return filter_rows(rows, allowed) if allowed else rows

    @functools.wraps(original_switch)
    def switch_model(*args, **kwargs):
        result = original_switch(*args, **kwargs)
        allowed = _allowed()
        if allowed and result.success and _norm(result.new_model) not in allowed:
            return type(result)(
                success=False,
                error_message=f"Model '{result.new_model}' is not in model.allowlist "
                f"({', '.join(sorted(allowed))}).")
        return result

    model_switch.list_authenticated_providers = list_authenticated_providers
    providers.list_authenticated_providers = list_authenticated_providers
    model_switch.switch_model = switch_model


if __name__ == "__main__":
    rows = [
        {"slug": "anthropic", "models": ["claude-opus-5", "claude-opus-5-5", "claude-fable-5-1", "claude-fable-5.1"], "total_models": 4},
        {"slug": "copilot", "models": ["claude-opus-5.5", "gpt-6-sol"], "total_models": 2},
        {"slug": "xai", "models": ["grok-4.6"], "total_models": 1},
    ]
    got = filter_rows(rows, {_norm("claude-opus-5-5"), _norm("claude-fable-5-1")})
    assert [(r["slug"], r["models"], r["total_models"]) for r in got] == [
        ("anthropic", ["claude-opus-5-5", "claude-fable-5-1"], 2),
        ("copilot", ["claude-opus-5.5"], 1),
    ], got
    print("ok")
