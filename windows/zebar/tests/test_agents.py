import unittest
from pathlib import Path
from unittest.mock import patch

import agents


class BridgeTests(unittest.TestCase):
    def setUp(self):
        self.socket = Path("/tmp/personal/herdr.sock")
        self.data = dict(agent="codex", agent_status="blocked", pane_id="w4R:p3",
                         workspace_id="w4R", terminal_id="term_123", cwd="/private/project",
                         terminal_title="sensitive", state_change_seq=5)

    def test_projection_and_ids(self):
        row = agents.project(self.socket, self.data, {"w4R": "2"})
        self.assertEqual(row["project"], "project")
        self.assertEqual(row["workspace"], "2")
        self.assertNotIn("private", str(row))
        self.assertNotIn("sensitive", str(row))
        self.assertNotEqual(row["id"], agents.project(Path("/other/herdr.sock"), self.data, {})["id"])
        self.assertIsNone(agents.project(self.socket, {**self.data, "agent": "shell"}, {}))
        self.assertIsNone(agents.project(self.socket, {**self.data, "pane_id": "x;bad"}, {}))

    @patch("agents.request")
    def test_stale_pane_cannot_be_focused(self, request):
        request.return_value = {"agents": [{**self.data, "terminal_id": "term_other"}]}
        with self.assertRaises(ValueError):
            agents.focus(self.socket, self.data)
        self.assertEqual(request.call_count, 1)

    @patch("agents.window_handle", return_value=123)
    @patch("agents.request")
    def test_focus_targets_only_current_pane(self, request, handle):
        request.side_effect = [{"agents": [self.data]}, {"type": "agent_info"}]
        self.assertEqual(agents.focus(self.socket, self.data), 123)
        request.assert_called_with(self.socket, "agent.focus", {"target": "w4R:p3"})
