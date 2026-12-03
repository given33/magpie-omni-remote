"""Magpie Library bindings and the explicit cross-project memory export boundary."""
from copy import deepcopy
import logging
from urllib.parse import unquote

from contracts import sensitive

ROUTES = dict(mcp="magpie-mcp", skills="magpie-skills", memory="magpie-memory")
PRIVATE_TYPES = {"lesson", "promotioncandidate", "retrospective"}


class MemoryIsolationError(ValueError):
    pass


def validate_bindings(value):
    expected = dict(schemaVersion=1, library="Magpie Library",
                    clients={client: ROUTES for client in ("t3code", "codex", "dsh")},
                    sharedMemory=dict(scope="cross-project", authorization="explicit",
                                      excludedSources=["LESSONS.md"],
                                      excludedTypes=["lesson", "promotionCandidate", "retrospective"]))
    if value != expected:
        raise ValueError("invalid Magpie Library binding or memory boundary")
    return value


def private_origin(value):
    if isinstance(value, dict):
        return any(private_origin(k) or private_origin(v) for k, v in value.items())
    if isinstance(value, (list, tuple)):
        return any(map(private_origin, value))
    if isinstance(value, str):
        value = unquote(value).casefold().strip()
        return "lessons.md" in value or value in PRIVATE_TYPES
    return False


def reject(reason):
    logging.getLogger(__name__).warning("shared_memory_refused reason=%s", reason)
    raise MemoryIsolationError(reason)


def sync_shared_memory_entries(entries, *, authorize, project):
    """Validate the entire batch before invoking the Library projection adapter once.

    authorize is the caller's trusted approval lookup for the exact record contents.
    The submitted record cannot grant itself permission. Refusals log no payload.
    """
    batch = []
    for entry in deepcopy(list(entries)):
        if private_origin(entry):
            reject("repository retrospective is isolated")
        if (not isinstance(entry, dict) or set(entry) != {"source", "type", "scope", "text"}
                or entry["type"] != "knowledge" or entry["scope"] != "cross-project"
                or not all(isinstance(v, str) and v.strip() and not sensitive(v) for v in entry.values())):
            reject("invalid cross-project knowledge")
        if authorize(deepcopy(entry)) is not True:
            reject("explicit approval required")
        batch.append(entry)
    if batch:
        project(ROUTES["memory"], batch)
    return len(batch)
