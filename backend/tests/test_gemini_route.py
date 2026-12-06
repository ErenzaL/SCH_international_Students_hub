"""Gemini route: direct API, a gateway base URL, or Vertex AI - selected by settings, nothing secret exposed."""
from __future__ import annotations

import json
from typing import Any

import pytest

from app.core.config import Settings
from app.services.llm.base import LLMError, build_llm_from_settings
from app.services.llm.gemini import GeminiRoute, make_genai_client


class Captured:
    def __init__(self) -> None:
        self.kwargs: dict[str, Any] = {}


@pytest.fixture
def captured(monkeypatch: pytest.MonkeyPatch) -> Captured:
    from google import genai

    cap = Captured()

    def fake_client(**kwargs: Any) -> object:
        cap.kwargs = kwargs
        return object()

    monkeypatch.setattr(genai, "Client", fake_client)
    return cap


def test_default_route_is_the_gemini_api_with_the_key(captured: Captured) -> None:
    s = Settings(_env_file=None, llm_provider="gemini", llm_api_key="test-key")
    llm = build_llm_from_settings(s)
    assert llm.route.name == "direct"                                   # type: ignore[attr-defined]
    llm._get_client()                                                    # type: ignore[attr-defined]
    assert captured.kwargs["api_key"] == "test-key" and "vertexai" not in captured.kwargs
    assert captured.kwargs["http_options"].base_url is None
    assert captured.kwargs["http_options"].retry_options.attempts == 1   # the provider owns retries


def test_gateway_route_keeps_the_key_and_changes_only_the_base_url(captured: Captured) -> None:
    url = "https://gateway.ai.cloudflare.com/v1/acct/sch-hub/google-ai-studio"
    s = Settings(_env_file=None, llm_provider="gemini", llm_api_key="test-key", gemini_base_url=url)
    llm = build_llm_from_settings(s)
    assert llm.route.name == "gateway"                                  # type: ignore[attr-defined]
    llm._get_client()                                                    # type: ignore[attr-defined]
    assert captured.kwargs["api_key"] == "test-key"
    assert captured.kwargs["http_options"].base_url == url + "/"
    assert not captured.kwargs["http_options"].headers                   # no token: unauthenticated gateway


def test_authenticated_gateway_sends_the_cloudflare_token_and_the_key(captured: Captured) -> None:
    url = "https://gateway.ai.cloudflare.com/v1/acct/sch-hub/google-ai-studio"
    s = Settings(_env_file=None, llm_provider="gemini", llm_api_key="test-key", gemini_base_url=url,
                 gemini_gateway_token="cf-token")
    build_llm_from_settings(s)._get_client()                             # type: ignore[attr-defined]
    assert captured.kwargs["api_key"] == "test-key"
    assert captured.kwargs["http_options"].headers == {"cf-aig-authorization": "Bearer cf-token"}


def test_vertex_route_uses_the_service_account_and_not_the_key(captured: Captured, monkeypatch) -> None:  # type: ignore[no-untyped-def]
    from google.oauth2 import service_account

    seen: dict[str, Any] = {}
    monkeypatch.setattr(service_account.Credentials, "from_service_account_info",
                        classmethod(lambda cls, info, scopes=None: seen.update(info=info, scopes=scopes) or "CREDS"))
    sa = json.dumps({"type": "service_account", "project_id": "sch-hub-123", "client_email": "x@y"})
    s = Settings(_env_file=None, llm_provider="gemini", llm_api_key="unused", gemini_vertex=True,
                 google_service_account_json=sa, google_cloud_location="us-central1")
    llm = build_llm_from_settings(s)
    assert llm.route.name == "vertex"                                   # type: ignore[attr-defined]
    llm._get_client()                                                    # type: ignore[attr-defined]
    k = captured.kwargs
    assert k["vertexai"] is True and k["project"] == "sch-hub-123" and k["location"] == "us-central1"
    assert k["credentials"] == "CREDS" and "api_key" not in k
    assert seen["scopes"] == ["https://www.googleapis.com/auth/cloud-platform"]


def test_vertex_route_errors_are_clear_and_secret_free(captured: Captured) -> None:
    with pytest.raises(LLMError) as e:
        make_genai_client("", GeminiRoute(vertex=True, service_account_json="{not json"))
    assert e.value.code == "llm_auth" and "not json" not in e.value.message
    with pytest.raises(LLMError) as e2:
        make_genai_client("", GeminiRoute(vertex=True))
    assert e2.value.code == "llm_auth"


def test_route_secrets_are_not_in_repr() -> None:
    s = Settings(_env_file=None, google_service_account_json='{"private_key": "SECRET"}',
                 gemini_gateway_token="SECRET2")
    assert "SECRET" not in repr(s) and "SECRET" not in repr(GeminiRoute.from_settings(s))
    assert "SECRET2" not in repr(s) and "SECRET2" not in repr(GeminiRoute.from_settings(s))


RELAY = "https://ref123.supabase.co/functions/v1/gemini-relay"


def test_supabase_relay_uses_the_projects_service_key_and_pins_tokyo(captured: Captured) -> None:
    s = Settings(_env_file=None, llm_provider="gemini", llm_api_key="test-key", gemini_base_url=RELAY,
                 supabase_url="https://ref123.supabase.co", supabase_service_role_key="service-key")
    llm = build_llm_from_settings(s)
    assert llm.route.name == "supabase-relay"                            # type: ignore[attr-defined]
    llm._get_client()                                                    # type: ignore[attr-defined]
    opts = captured.kwargs["http_options"]
    assert captured.kwargs["api_key"] == "test-key"                       # usage stays on the AI Studio key
    assert opts.base_url == RELAY + "/"
    assert opts.headers == {"x-relay-token": "service-key", "x-region": "ap-northeast-1"}


def test_supabase_relay_region_and_token_can_be_overridden(captured: Captured) -> None:
    s = Settings(_env_file=None, llm_provider="gemini", llm_api_key="k", gemini_base_url=RELAY,
                 supabase_url="https://ref123.supabase.co", supabase_service_role_key="service-key",
                 gemini_gateway_token="relay-token", gemini_gateway_region="us-east-1")
    build_llm_from_settings(s)._get_client()                             # type: ignore[attr-defined]
    assert captured.kwargs["http_options"].headers == {"x-relay-token": "relay-token", "x-region": "us-east-1"}


def test_service_key_is_never_sent_to_another_supabase_project(captured: Captured) -> None:
    s = Settings(_env_file=None, llm_provider="gemini", llm_api_key="k",
                 gemini_base_url="https://someone-else.supabase.co/functions/v1/gemini-relay",
                 supabase_url="https://ref123.supabase.co", supabase_service_role_key="service-key")
    build_llm_from_settings(s)._get_client()                             # type: ignore[attr-defined]
    headers = captured.kwargs["http_options"].headers or {}
    assert "service-key" not in str(headers) and "x-relay-token" not in headers
