"""What the migration smoke compares when an update installs nothing."""

from __future__ import annotations

from pathlib import Path
import shutil
import tempfile
import unittest

from pluginlib.sources import UNVERSIONED_PARTS
from smoke_plugins import SmokeError, same_tree


class DeliveryTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.source = Path(temporary.name) / "source"
        self.installed = Path(temporary.name) / "installed"
        for name in ("skills/x/SKILL.md", "agents/a.md", "evals/case/prompt.md"):
            (self.source / name).parent.mkdir(parents=True, exist_ok=True)
            (self.source / name).write_text("one\n", encoding="utf-8")
        shutil.copytree(self.source, self.installed)

    def test_a_change_the_version_leaves_out_is_no_missing_update(self) -> None:
        (self.source / "evals/case/prompt.md").write_text("two\n", encoding="utf-8")
        (self.source / "evals/case/new.md").write_text("two\n", encoding="utf-8")
        same_tree(self.installed, self.source, "fixture", UNVERSIONED_PARTS)
        with self.assertRaises(SmokeError):
            same_tree(self.installed, self.source, "fixture")

    def test_what_a_session_loads_is_compared_even_when_generated(self) -> None:
        for name in ("skills/x/SKILL.md", "agents/a.md"):
            with self.subTest(name):
                (self.source / name).write_text("two\n", encoding="utf-8")
                with self.assertRaisesRegex(SmokeError, name):
                    same_tree(self.installed, self.source, "fixture", UNVERSIONED_PARTS)
                (self.source / name).write_text("one\n", encoding="utf-8")


if __name__ == "__main__":
    unittest.main()
