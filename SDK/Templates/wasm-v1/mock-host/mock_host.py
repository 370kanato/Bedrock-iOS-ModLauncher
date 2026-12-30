#!/usr/bin/env python3
"""Deterministic BeMod host-contract simulator; it does not execute Wasm."""

from dataclasses import dataclass, field


class HostError(Exception):
    pass


@dataclass
class MockHost:
    declared_imports: set[str]
    declared_permissions: set[str]
    granted_permissions: set[str]
    maximum_calls: int = 128
    maximum_payload_bytes: int = 1_048_576
    maximum_work_units: int = 100_000
    calls: int = 0
    payload_bytes: int = 0
    work_units: int = 0
    log_messages: list[str] = field(default_factory=list)

    IMPORT_PERMISSIONS = {
        "bemod.log": None,
        "bemod.storage.read": "permission.files.mod-data.read",
        "bemod.storage.write": "permission.files.mod-data.write",
        "bemod.game_snapshot": "permission.game.snapshot.read",
    }

    def call(self, import_name: str, payload: bytes = b"", work_units: int = 1):
        if not isinstance(payload, bytes):
            raise HostError("invalid_payload")
        if not isinstance(work_units, int) or isinstance(work_units, bool) or work_units < 0:
            raise HostError("invalid_work_units")
        if import_name not in self.IMPORT_PERMISSIONS:
            raise HostError("unknown_import")
        if import_name not in self.declared_imports:
            raise HostError("import_not_declared")
        permission = self.IMPORT_PERMISSIONS[import_name]
        if permission is not None:
            if permission not in self.declared_permissions:
                raise HostError("permission_not_declared")
            # Re-check current grants on every operation; do not cache consent.
            if permission not in self.granted_permissions:
                raise HostError("permission_denied")

        next_values = (
            self.calls + 1,
            self.payload_bytes + len(payload),
            self.work_units + work_units,
        )
        if (next_values[0] > self.maximum_calls or
                next_values[1] > self.maximum_payload_bytes or
                next_values[2] > self.maximum_work_units):
            raise HostError("host_budget_exceeded")
        self.calls, self.payload_bytes, self.work_units = next_values

        if import_name == "bemod.log":
            try:
                message = payload.decode("utf-8", errors="strict")
            except UnicodeDecodeError as exc:
                raise HostError("invalid_utf8") from exc
            self.log_messages.append(message)
            return 0
        return 0


def self_test():
    host = MockHost(
        declared_imports={"bemod.log", "bemod.storage.read"},
        declared_permissions={"permission.files.mod-data.read"},
        granted_permissions={"permission.files.mod-data.read"},
        maximum_calls=3,
    )
    host.call("bemod.log", b"hello")
    host.call("bemod.storage.read", b"key")
    host.call("bemod.game_snapshot", b'{"event":"tick"}')
    assert host.log_messages == ["hello"]
    host.granted_permissions.clear()
    try:
        host.call("bemod.game_snapshot", b"{}")
    except HostError as error:
        assert str(error) == "permission_denied"
    else:
        raise AssertionError("revoked game snapshot permission was incorrectly accepted")
    try:
        host.call("bemod.log", b"third")
    except HostError as error:
        assert str(error) == "host_budget_exceeded"
    else:
        raise AssertionError("host call budget was not enforced")
    try:
        host.call("bemod.log", b"negative", work_units=-1)
    except HostError as error:
        assert str(error) == "invalid_work_units"
    else:
        raise AssertionError("negative work budget was accepted")
    print("Mock Host self-test passed (simulation only)")


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    else:
        parser.error("use --self-test")
