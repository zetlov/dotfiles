export type Entry = { title: string; start: number; end: number; allDay: boolean };
export type Task = { id: string; title: string; due: string };
type Status = 'ok' | 'setup' | 'error';
export type Agenda = { events: Entry[]; tasks: Task[]; google: Status; todoist: Status };
const pad = (n: number) => String(n).padStart(2, '0');

export function dayKey(ms: number) {
  const d = new Date(ms);
  return [d.getFullYear(), pad(d.getMonth() + 1), pad(d.getDate())].join('-');
}

export function shiftMonth(day: string, offset: number) {
  const d = new Date(day + 'T12:00');
  return dayKey(new Date(d.getFullYear(), d.getMonth() + offset, 1).getTime());
}

export function monthGrid(day: string) {
  const first = new Date(shiftMonth(day, 0) + 'T12:00');
  const offset = (first.getDay() + 6) % 7;
  return Array.from({ length: 42 }, (_, i) =>
    dayKey(new Date(first.getFullYear(), first.getMonth(), 1 + i - offset).getTime()));
}

export function onDay(event: Entry, key: string) {
  const d = new Date(key + 'T00:00');
  return event.end > d.getTime() && event.start < d.setDate(d.getDate() + 1);
}

export function nextEvent(events: Entry[], now: number) {
  return events.find(event => !event.allDay && event.start >= now && dayKey(event.start) === dayKey(now));
}

export function agenda(text: string): Agenda {
  const value = JSON.parse(text);
  const states = ['ok', 'setup', 'error'];
  if (!states.includes(value?.google) || !states.includes(value?.todoist) ||
    !Array.isArray(value.events) || !value.events.every((e: Entry) =>
      typeof e?.title === 'string' && typeof e.allDay === 'boolean' &&
      Number.isSafeInteger(e.start) && Number.isSafeInteger(e.end) && e.start < e.end) ||
    !Array.isArray(value.tasks) || !value.tasks.every((t: Task) =>
      typeof t?.id === 'string' && /^[a-zA-Z0-9_-]{1,64}$/.test(t.id) &&
      typeof t.title === 'string' && typeof t.due === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(t.due))) {
    throw new Error('Invalid agenda');
  }
  return value;
}

export function clock(ms: number) {
  const d = new Date(ms);
  return pad(d.getHours()) + ':' + pad(d.getMinutes());
}

export function todayArgs(profile: 'desktop' | 'surface') {
  return ['-d', profile === 'surface' ? 'alarm' : 'archlinux', '--cd', '~', '--exec',
    '/usr/bin/python3', '-I', 'dotfiles/windows/zebar/today.py'];
}
