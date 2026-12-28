"""Local Google iCal and Todoist adapter. Only projected display data goes to stdout."""
import getpass
import importlib.util
import json
import os
from pathlib import Path
import re
import sys
import tempfile
from datetime import datetime, timedelta
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, Request, build_opener
from zoneinfo import ZoneInfo

ROOT = Path.home() / '.config/zetshell/today'
CONFIG = ROOT / 'accounts.json'
ZONE = ZoneInfo('Asia/Tokyo')
API = 'https://api.todoist.com/api/v1/tasks/'
TASK = re.compile('[A-Za-z0-9_-]{1,64}')


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        raise ValueError('Unexpected redirect')


def request(url, token=None, method='GET'):
    headers = {'Authorization': 'Bearer ' + token} if token else {}
    req = Request(url, headers=headers, method=method)
    with build_opener(NoRedirect()).open(req, timeout=15) as response:
        data = response.read(16 * 1024 * 1024 + 1)
        if len(data) > 16 * 1024 * 1024:
            raise ValueError('Too large')
        return data


def validate_calendar(url):
    if not re.fullmatch(r'https://calendar\.google\.com/calendar/ical/[^/?#\s]+/private-[\w-]+/basic\.ics', url):
        raise ValueError('Expected a Google secret iCal address')
    return url


def has_calendar():
    return importlib.util.find_spec('recurring_ical_events') is not None


def stamp(value):
    if not isinstance(value, datetime):
        value = datetime.combine(value, datetime.min.time())
    return int((value if value.tzinfo else value.replace(tzinfo=ZONE)).timestamp() * 1000)


def events(raw, now):
    import icalendar
    import recurring_ical_events

    start = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    calendar = icalendar.Calendar.from_ical(raw)
    instances = recurring_ical_events.of(calendar).between(start - timedelta(days=32),
                                                         start + timedelta(days=63))
    result = []
    for event in instances:
        if event.get('STATUS') == 'CANCELLED':
            continue
        begin = event.decoded('DTSTART')
        end = event.decoded('DTEND', begin)
        result.append(dict(title=str(event.get('SUMMARY') or 'Busy')[:180],
                           start=stamp(begin), end=max(stamp(begin) + 1, stamp(end)),
                           allDay=not isinstance(begin, datetime)))
    return sorted(result, key=lambda row: row['start'])


def tasks(token):
    params = {'query': 'today | overdue', 'lang': 'en', 'limit': 100}
    result = []
    for _ in range(20):
        page = json.loads(request(API + 'filter?' + urlencode(params), token))
        for row in page['results']:
            if not TASK.fullmatch(row['id']):
                raise ValueError('Invalid task')
            due = row['due']['date'][:10]
            datetime.strptime(due, '%Y-%m-%d')
            result.append(dict(id=row['id'], title=row['content'][:240], due=due))
        if not page.get('next_cursor'):
            return sorted(result, key=lambda row: row['due'])
        params['cursor'] = page['next_cursor']
    raise ValueError('Task limit exceeded')


def close_task(task_id, token):
    if not TASK.fullmatch(task_id) or not token:
        raise ValueError('Invalid task')
    request(API + task_id + '/close', token, 'POST')


def snapshot(config):
    result = dict(google='setup', todoist='setup', events=[], tasks=[])
    if config.get('url'):
        try:
            raw = request(validate_calendar(config['url']))
            result.update(google='ok', events=events(raw, datetime.now(ZONE)))
        except Exception:
            result['google'] = 'error'
    if config.get('token'):
        try:
            result.update(todoist='ok', tasks=tasks(config['token']))
        except Exception:
            result['todoist'] = 'error'
    return result


def configure(config):
    if not sys.stdin.isatty():
        raise ValueError('Interactive terminal required')
    print('Enter to keep current value, - to disconnect.')
    for key, label in [('url', 'Google secret iCal URL'), ('token', 'Todoist API token')]:
        value = getpass.getpass(label + ': ').strip()
        if value == '-':
            config.pop(key, None)
        elif value:
            config[key] = validate_calendar(value) if key == 'url' else value
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode='w', dir=ROOT, delete=False) as temp:
        json.dump(config, temp)
    os.replace(temp.name, CONFIG)
    print('Saved locally. Refresh Today in Zebar.')


def main(args):
    config = {}
    if CONFIG.exists():
        if CONFIG.stat().st_mode & 0o077:
            raise PermissionError('Unsafe configuration permissions')
        config = json.loads(CONFIG.read_text())
    if args == ['setup']:
        configure(config)
    elif len(args) == 2 and args[0] == 'close':
        close_task(args[1], config['token'])
    elif not args:
        print(json.dumps(snapshot(config), separators=(',', ':')))
    else:
        raise ValueError('Unknown action')


if __name__ == '__main__':
    try:
        sys.path.insert(0, str(Path.home() / '.local/share/zetshell/today/packages'))
        main(sys.argv[1:])
    except Exception:
        sys.exit('Today failed. Check local configuration, permissions and connection.')
