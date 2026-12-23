"""Optional AI research: given a trouble code and the vehicle, ask Claude (with
the web search tool) to pull from reputable forums, sites and videos and write a
practical fix guide. Uses the user's own Anthropic API key, stored locally.

Called only when the user has entered a key in Settings. Implemented with raw
HTTP so the Anthropic SDK is not a packaging dependency.
"""
from __future__ import annotations

import json
from typing import Dict, List, Optional

import aiohttp

API_URL = "https://api.anthropic.com/v1/messages"
ANTHROPIC_VERSION = "2023-06-01"


def _prompt(code: str, info: dict, vehicle: dict) -> str:
    year = vehicle.get("year", "")
    model = vehicle.get("model", "")
    from ..knowledge.vehicles import engine_label
    engine = engine_label(vehicle.get("engine", "3rz"))
    offline = "; ".join(info.get("causes", [])[:3])
    return (
        f"I have a {year} Toyota {model} with the {engine} engine showing OBD-II code {code} "
        f"({info.get('title', '')}).\n\n"
        f"Search the web for how owners and mechanics diagnose and fix this specific code on this "
        f"generation of Toyota truck. Prefer reputable sources: Toyota forums (e.g. YotaTech, "
        f"Tacoma World, T4R.org, IH8MUD), repair databases, and well-regarded mechanic YouTube channels.\n\n"
        f"Write a practical guide with these sections:\n"
        f"1. What this code means on this engine\n"
        f"2. Most likely causes for THIS truck, most common first\n"
        f"3. Step-by-step diagnosis (cheapest/most likely checks first)\n"
        f"4. Typical repair cost range for DIY vs a shop\n"
        f"5. Specific parts owners recommend (with Toyota/OEM part notes where known)\n\n"
        f"Keep it concise and actionable. For reference, common generic causes are: {offline}. "
        f"Cite your sources inline. If you link a helpful YouTube video, include the URL."
    )


async def research_code(code: str, info: dict, vehicle: dict, settings: dict,
                        timeout: float = 90.0) -> Dict:
    """Return {ok, text, citations:[{title,url}], error}."""
    key = settings.get("ai_api_key", "").strip()
    if not key:
        return {"ok": False, "error": "No Anthropic API key set. Add one in Settings to use AI research."}
    model = settings.get("ai_model") or "claude-sonnet-4-5"
    tool = settings.get("ai_tool") or "web_search_20250305"

    body = {
        "model": model,
        "max_tokens": 2048,
        "messages": [{"role": "user", "content": _prompt(code, info, vehicle)}],
        "tools": [{"type": tool, "name": "web_search", "max_uses": 5}],
    }
    headers = {
        "x-api-key": key,
        "anthropic-version": ANTHROPIC_VERSION,
        "content-type": "application/json",
    }
    try:
        timeout_cfg = aiohttp.ClientTimeout(total=timeout)
        async with aiohttp.ClientSession(timeout=timeout_cfg) as session:
            async with session.post(API_URL, headers=headers, data=json.dumps(body)) as resp:
                payload = await resp.json()
                if resp.status != 200:
                    msg = payload.get("error", {}).get("message", f"HTTP {resp.status}")
                    return {"ok": False, "error": _friendly_error(resp.status, msg)}
                return _extract(payload)
    except aiohttp.ClientError as e:
        return {"ok": False, "error": f"Network error reaching the Anthropic API: {e}"}
    except Exception as e:
        return {"ok": False, "error": f"Unexpected error: {e}"}


def _friendly_error(status: int, msg: str) -> str:
    if status == 401:
        return "The API key was rejected (401). Check the key in Settings."
    if status == 404 and "model" in msg.lower():
        return (f"The model name was not found: {msg}. Change 'AI model' in Settings to a current "
                "model that supports web search.")
    if status == 400 and "web_search" in msg.lower():
        return (f"The web search tool was rejected: {msg}. Your organization's admin may need to enable "
                "web search in the Anthropic Console, or try a different tool version in Settings.")
    if status == 429:
        return "Rate limited by the Anthropic API (429). Wait a moment and try again."
    return f"Anthropic API error ({status}): {msg}"


def _extract(payload: dict) -> Dict:
    text_parts: List[str] = []
    citations: List[dict] = []
    seen = set()
    for block in payload.get("content", []):
        if block.get("type") == "text":
            text_parts.append(block.get("text", ""))
            for cit in block.get("citations", []) or []:
                url = cit.get("url")
                if url and url not in seen:
                    seen.add(url)
                    citations.append({"title": cit.get("title") or url, "url": url})
    text = "".join(text_parts).strip()
    if not text:
        return {"ok": False, "error": "The model returned no text. Try again."}
    return {"ok": True, "text": text, "citations": citations}
