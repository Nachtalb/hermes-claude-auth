# pyright: reportMissingImports=false, reportUnknownMemberType=false, reportUnknownParameterType=false, reportMissingParameterType=false, reportUnknownVariableType=false, reportUnknownArgumentType=false, reportAttributeAccessIssue=false
"""Regression: the CredentialPool.select() hook must forward every argument.

hermes-agent fb358d4379 (2026-09-15) added a keyword-only ``model=`` parameter
to ``CredentialPool.select``; a hook with a fixed ``(self)`` signature raised
``TypeError: hooked_select() got an unexpected keyword argument 'model'`` on
every provider resolution, which Hermes reported as "No inference provider is
configured yet".
"""

import sys
import types
from typing import Any, Optional

import pytest

import anthropic_billing_bypass as bypass


@pytest.fixture
def fake_pool_module(monkeypatch):
    seen: dict[str, Any] = {}

    class _Entry:
        def __init__(self, uuid: Optional[str]) -> None:
            self.account_uuid = uuid
            self.label = "fake"

    class CredentialPool:
        provider = "anthropic"

        def select(self, *, model: Optional[str] = None):
            seen["model"] = model
            return _Entry("uuid-for-" + (model or "default"))

    module = types.ModuleType("agent.credential_pool")
    module.CredentialPool = CredentialPool  # type: ignore[attr-defined]
    pkg = types.ModuleType("agent")
    pkg.credential_pool = module  # type: ignore[attr-defined]
    monkeypatch.setitem(sys.modules, "agent", pkg)
    monkeypatch.setitem(sys.modules, "agent.credential_pool", module)
    return CredentialPool, seen


def test_hooked_select_forwards_model_kwarg(fake_pool_module, monkeypatch):
    CredentialPool, seen = fake_pool_module
    captured: list[Optional[str]] = []
    monkeypatch.setattr(bypass, "set_active_account_uuid", captured.append)

    bypass._install_pool_select_hook()
    assert getattr(CredentialPool, "_BILLING_BYPASS_SELECT_HOOK", False)

    entry = CredentialPool().select(model="claude-sonnet-4-6")

    assert seen["model"] == "claude-sonnet-4-6"
    assert entry.account_uuid == "uuid-for-claude-sonnet-4-6"
    assert captured == ["uuid-for-claude-sonnet-4-6"]


def test_hooked_select_still_works_without_arguments(fake_pool_module, monkeypatch):
    CredentialPool, seen = fake_pool_module
    monkeypatch.setattr(bypass, "set_active_account_uuid", lambda _uuid: None)

    bypass._install_pool_select_hook()
    entry = CredentialPool().select()

    assert seen["model"] is None
    assert entry.account_uuid == "uuid-for-default"
