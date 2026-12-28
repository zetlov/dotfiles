import json
import unittest
from datetime import datetime
from unittest.mock import patch

import today


class AgendaTests(unittest.TestCase):
    def test_missing_credentials_are_independent(self):
        with patch.object(today, 'request') as request:
            data = today.snapshot({})
            request.assert_not_called()
            self.assertEqual((data['google'], data['todoist']), ('setup', 'setup'))

    def test_rejects_external_urls_and_invalid_ids(self):
        for url in ['http://calendar.google.com/calendar/ical/x/private-y/basic.ics',
                    'https://calendar.google.com.evil/calendar/ical/x/private-y/basic.ics']:
            self.assertRaises(ValueError, today.validate_calendar, url)
        self.assertRaises(ValueError, today.close_task, 'a;exit', 'example')

    def test_task_projection_and_cursor(self):
        rows = [{'id': 'a12', 'content': 'A', 'due': {'date': '2026-12-10'}, 'description': 'private'}]
        pages = [json.dumps({'results': rows, 'next_cursor': 'xyz'}), '{"results":[],"next_cursor":null}']
        with patch.object(today, 'request', side_effect=pages) as fetch:
            tasks = today.tasks('example')
            self.assertEqual(tasks, [{'id': 'a12', 'title': 'A', 'due': '2026-12-10'}])
            self.assertIn('cursor=xyz', fetch.call_args.args[0])

    def test_private_errors_are_not_returned(self):
        with patch.object(today, 'tasks', side_effect=ValueError('sensitive')):
            data = today.snapshot({'token': 'example'})
            self.assertEqual(data['todoist'], 'error')
            self.assertNotIn('sensitive', str(data))

    @unittest.skipUnless(today.has_calendar(), 'Run with the Today environment for iCal integration')
    def test_recurring_exceptions_and_all_day(self):
        raw = b"""BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:one
DTSTART;VALUE=DATE:20281230
DTEND;VALUE=DATE:20281231
RRULE:FREQ=DAILY;COUNT=3
EXDATE;VALUE=DATE:20281231
SUMMARY:Holiday
END:VEVENT
END:VCALENDAR"""
        rows = today.events(raw, datetime(2028, 12, 1, tzinfo=today.ZONE))
        self.assertEqual(len(rows), 2)
        self.assertTrue(rows[0]['allDay'])
        self.assertEqual(rows[1]['start'] - rows[0]['start'], 172800000)
