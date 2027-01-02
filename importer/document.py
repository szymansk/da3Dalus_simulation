"""Read an AIRPLANE-GEOMETRY document from a file or from the da3Dalus agent interface."""

from __future__ import annotations

import asyncio
import json
from pathlib import Path
from typing import Any

import numpy as np

DEFAULT_MCP_URL = "http://localhost:8001/mcp-agent/"


def load_document_file(path: Path) -> dict[str, Any]:
    """Load a document and resolve airfoil file names that lie next to it."""
    document = json.loads(path.read_text(encoding="utf-8"))
    for wing in document["wings"].values():
        for section in wing["x_secs"]:
            section["airfoil"] = _resolve_airfoil(section["airfoil"], path.parent)
    return document


def _resolve_airfoil(airfoil: Any, folder: Path) -> Any:
    if not isinstance(airfoil, str) or airfoil.lower().startswith("naca"):
        return airfoil
    name = Path(airfoil).name
    for candidate in (folder / airfoil, folder / name, folder / "components" / "airfoils" / name):
        if candidate.is_file():
            return {"coordinates": read_selig_file(candidate), "name": candidate.stem}
    raise FileNotFoundError(f"airfoil file {airfoil!r} not found next to {folder}")


def read_selig_file(path: Path) -> list[list[float]]:
    points = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = line.replace(",", " ").split()
        try:
            x, y = float(parts[0]), float(parts[1])
        except (IndexError, ValueError):
            continue
        points.append([x, y])
    if len(points) < 10:
        raise ValueError(f"{path} holds no airfoil coordinates")
    return points


async def _call(url: str, tool: str, arguments: dict[str, Any]) -> dict[str, Any]:
    from fastmcp import Client

    async with Client(url, timeout=600) as client:
        result = await client.call_tool(tool, arguments)
        return result.structured_content or json.loads(result.content[0].text)


def call_da3dalus(tool: str, arguments: dict[str, Any] | None = None, url: str = DEFAULT_MCP_URL) -> dict[str, Any]:
    return asyncio.run(_call(url, tool, arguments or {}))


def list_da3dalus_aircraft(url: str = DEFAULT_MCP_URL) -> list[dict[str, Any]]:
    answer = call_da3dalus("list_aircraft", url=url)
    return next(value for value in answer.values() if isinstance(value, list))


def load_document_from_da3dalus(name_or_id: str, url: str = DEFAULT_MCP_URL) -> dict[str, Any]:
    matches = [a for a in list_da3dalus_aircraft(url) if name_or_id in (a["id"], a["name"])]
    if len(matches) != 1:
        raise LookupError(f"{len(matches)} aircraft match {name_or_id!r}; pass the id")
    answer = call_da3dalus("get_geometry", {"aircraft_id": matches[0]["id"], "airfoils": "inline"}, url)
    document = answer.get("document") or answer.get("geometry") or answer
    if "wings" not in document:
        raise ValueError(f"unexpected get_geometry answer with keys {sorted(answer)}")
    return document


def section_array(wing: dict[str, Any], key: str) -> np.ndarray:
    return np.array([section[key] if section.get(key) is not None else 0.0 for section in wing["x_secs"]], dtype=float)
