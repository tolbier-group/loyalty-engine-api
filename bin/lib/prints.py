"""The fingerprints of the printed documents, shared by the print scripts.

A folder of prints keeps prints.json, which its script writes after printing:

    {
      "documents": "docs/use-cases/*_use_cases.md",
      "script": "bin/use-cases-pdf",
      "prints": {
        "docs/use-cases/members_use_cases.pdf": {
          "sources": ["docs/use-cases/members_use_cases.md", ...],
          "tools": ["@mermaid-js/mermaid-cli@12.2.0"],
          "sha256": "..."
        }
      }
    }

`documents` is the glob of the documents that each need a print, `sources`
the repository paths a print is made from, `tools` the pinned renderers that
change it, and `sha256` the fingerprint of both: the SHA-256 of the lines
`file <path> <SHA-256 of its content>\n`, one per source in order, then
`tool <tool>\n`, one per tool in order. LoyaltyEngineApi.Prints computes the
same fingerprint, so the test suite fails when a source changed after its
print.
"""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def fingerprint(sources, tools):
    digest = hashlib.sha256()
    for path in sources:
        content = hashlib.sha256((ROOT / path).read_bytes()).hexdigest()
        digest.update(f"file {path} {content}\n".encode())
    for tool in tools:
        digest.update(f"tool {tool}\n".encode())
    return digest.hexdigest()


def record(folder, script, documents, prints):
    """Writes folder/prints.json: prints maps each print's path to its sources and tools."""
    manifest = {
        "documents": documents,
        "script": script,
        "prints": {
            path: {"sources": sources, "tools": tools, "sha256": fingerprint(sources, tools)}
            for path, (sources, tools) in sorted(prints.items())
        },
    }
    (ROOT / folder / "prints.json").write_text(json.dumps(manifest, indent=2) + "\n")
