import importlib.util
import struct
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "tools" / "macho_patch_load_command.py"
SPEC = importlib.util.spec_from_file_location("macho_patch_load_command", SCRIPT)
PATCHER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PATCHER)


def fixture():
    # A minimal but structurally realistic __TEXT segment with one file-backed
    # section. The load-command padding ends before that section begins.
    segname = b"__TEXT\0" + b"\0" * 9
    sectname = b"__text\0" + b"\0" * 9
    segment_size = 72 + 80
    segment = struct.pack(
        "<II16sQQQQiiII",
        PATCHER.LC_SEGMENT_64, segment_size, segname,
        0x100000000, 4096, 0, 4096, 7, 5, 1, 0
    )
    section = struct.pack(
        "<16s16sQQIIIIIIII",
        sectname, segname, 0x100000400, 64, 512, 2, 0, 0, 0, 0, 0, 0
    )
    segment_cmd = segment + section

    rpath = b"@executable_path/Frameworks\0"
    rpath_size = (12 + len(rpath) + 7) & ~7
    rpath_cmd = struct.pack("<III", PATCHER.LC_RPATH, rpath_size, 12)
    rpath_cmd += rpath + b"\0" * (rpath_size - 12 - len(rpath))
    sig_cmd = struct.pack("<IIII", PATCHER.LC_CODE_SIGNATURE, 16, 2048, 2048)
    commands = segment_cmd + rpath_cmd + sig_cmd
    header = struct.pack(
        "<IiiIIIII", PATCHER.MH_MAGIC_64, PATCHER.CPU_TYPE_ARM64, 0,
        PATCHER.MH_EXECUTE, 3, len(commands), 0, 0
    )
    return header + commands + b"\0" * (4096 - 32 - len(commands))


class MachOPatcherTests(unittest.TestCase):
    def test_patch_is_copy_only_and_adds_load_command(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "minecraftpe"
            output = Path(directory) / "patched"
            original = fixture()
            source.write_bytes(original)
            report = PATCHER.patch(source, output)
            patched = output.read_bytes()
            self.assertEqual(source.read_bytes(), original)
            self.assertEqual(struct.unpack_from("<I", patched, 16)[0], 4)
            self.assertEqual(
                struct.unpack_from("<I", patched, 20)[0],
                len(original[32:32 + struct.unpack_from("<I", original, 20)[0]])
                + report["required_load_command_bytes"]
            )
            self.assertIn(
                PATCHER.INSTALL_NAME.encode(),
                patched[report["command_end"]:report["proposed_insertion_end"]]
            )
            self.assertTrue(report["requires_full_app_resign"])
            self.assertTrue(Path(str(output) + ".report.json").exists())

    def test_refuses_overwrite(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "minecraftpe"
            source.write_bytes(fixture())
            with self.assertRaises(ValueError):
                PATCHER.patch(source, source)

    def test_refuses_nonzero_insertion(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "minecraftpe"
            data = bytearray(fixture())
            command_end = 32 + struct.unpack_from("<I", data, 20)[0]
            data[command_end] = 1
            source.write_bytes(data)
            with self.assertRaises(ValueError):
                PATCHER.inspect(source)


if __name__ == "__main__":
    unittest.main()
