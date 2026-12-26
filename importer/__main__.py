"""Command line: import an aircraft from a document file or from the running da3Dalus."""

from __future__ import annotations

import argparse
import re
from pathlib import Path

from .document import DEFAULT_MCP_URL, list_da3dalus_aircraft, load_document_file, load_document_from_da3dalus
from .package import write_package

GAME_AIRCRAFT = Path(__file__).resolve().parent.parent / "game" / "aircraft"


def main() -> None:
    parser = argparse.ArgumentParser(prog="importer", description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    from_file = commands.add_parser("file", help="import one or more geometry documents")
    from_file.add_argument("documents", nargs="+", type=Path)
    from_service = commands.add_parser("da3dalus", help="import aircraft by name or id from the running da3Dalus")
    from_service.add_argument("aircraft", nargs="+")
    listing = commands.add_parser("list", help="list the aircraft of the running da3Dalus")
    for command in (from_service, listing):
        command.add_argument("--url", default=DEFAULT_MCP_URL)
    for command in (from_file, from_service):
        command.add_argument("--output", type=Path, default=GAME_AIRCRAFT)
        command.add_argument("--strength", type=Path, help="structure_strength file of the construction plugin")
        command.add_argument("--mass", type=float, help="flying mass in kg, if the document has none or a wrong one")
    arguments = parser.parse_args()
    if arguments.command == "list":
        for aircraft in list_da3dalus_aircraft(arguments.url):
            print(f"{aircraft['id']}  {aircraft['name']}  {aircraft['mass_kg']} kg")
        return
    if arguments.command == "file":
        documents = [load_document_file(path) for path in arguments.documents]
    else:
        documents = [load_document_from_da3dalus(name, arguments.url) for name in arguments.aircraft]
    for document in documents:
        if arguments.mass:
            document["total_mass_kg"] = arguments.mass
        folder = arguments.output / re.sub(r"[^a-z0-9]+", "_", document["name"].lower()).strip("_")
        package = write_package(document, folder, arguments.strength)
        print(f"{document['name']}: {package['mass_kg']:.2f} kg, {len(package['strips'])} strips -> {folder}")
        for assumption in package["assumptions"]:
            print(f"  - {assumption}")


if __name__ == "__main__":
    main()
