"""Tests that Scripts/website.py finds each mistake. Run: python3 -B Scripts/test_website.py"""

import json
import pathlib
import shutil
import tempfile
import unittest

import website


class SiteCheck(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)
        skip = shutil.ignore_patterns("*.mp4", "*.gif", "research", "superpowers", "adr")
        shutil.copytree(website.ROOT / "docs", self.root / "docs", ignore=skip)
        (self.root / "docs/media/demo.mp4").touch()
        for name, _ in website.FACTS.values():
            (self.root / name).parent.mkdir(parents=True)
            shutil.copy(website.ROOT / name, self.root / name)

    def edit(self, name, old, new):
        path = self.root / name
        text = path.read_text()
        self.assertIn(old, text)
        path.write_text(text.replace(old, new))

    def values(self, **changes):
        path = self.root / "docs/_data/site.json"
        path.write_text(json.dumps(json.loads(path.read_text()) | changes))

    def assertFinds(self, part):
        self.assertTrue([e for e in website.problems(self.root) if part in e], part)

    def test_the_site_is_correct(self):
        self.assertEqual(website.problems(self.root), [])

    def test_a_new_version_of_the_app(self):
        self.edit("Apps/Project.swift", '"MARKETING_VERSION": "', '"MARKETING_VERSION": "9')
        self.assertFinds("version is")

    def test_a_new_robot_software(self):
        self.values(robotSoftware="1.0.0")
        self.assertFinds("robotSoftware is")

    def test_a_release_from_the_future(self):
        self.values(released="99.0.0")
        self.assertFinds("released is")

    def test_a_function_that_people_do_not_have(self):
        self.values(released="0.8.1", notReleased={"0.8.2": ["Tap a Feeling"]})
        self.assertFinds("must not name it yet")

    def test_a_released_version_leaves_the_list(self):
        self.values(released="0.8.2", notReleased={"0.8.2": ["something new"]})
        self.assertFinds("people have 0.8.2 now")

    def test_the_address_for_app_store_connect(self):
        self.edit("docs/privacy.md", "permalink: /privacy.html", "permalink: /policy.html")
        self.assertFinds("/privacy.html")

    def test_a_missing_file(self):
        (self.root / "docs/media/app/feel-dark.png").unlink()
        self.assertFinds("feel-dark.png is missing")

    def test_a_file_from_another_address(self):
        self.edit("docs/index.html", "assets/robot.js", "https://example.com/robot.js")
        self.assertFinds("must come from the site itself")

    def test_an_anchor_without_a_target(self):
        self.edit("docs/index.html", 'id="devices"', 'id="other"')
        self.assertFinds("no target for index.html#devices")


if __name__ == "__main__":
    unittest.main()
