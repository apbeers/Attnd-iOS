#!/usr/bin/env python3
"""The customer journey's iOS participant (attnd-web docs/system/journey.md → The iOS participant; docs/testing.md).

Joins a run the web participant made, as an attendee on an iOS simulator driven with simctl, and posts its own marks
as participant `ios` with the web participant's step names. The app (a Debug simulator build against the dev server)
reports what it shows in Documents/attnd-journey.json (Attnd/JourneyProbe.swift); this script compares that with the
attendees' API and takes a screenshot per step. Stdlib only.

    JOURNEY_SERVER=https://dev.attnd.app JOURNEY_CI_KEY=… ATTND_API_KEY=… JOURNEY_RUN=<run> \\
    JOURNEY_APP=build/JourneyDerivedData/Build/Products/Debug-iphonesimulator/Attnd.app JOURNEY_DEVICE=<udid> \\
    python3 scripts/ci/journey.py        # scripts/ci/journey.sh builds the app, boots a simulator and runs this

Environment:
  JOURNEY_SERVER          the server (never production: attnd.app is refused)
  JOURNEY_CI_KEY          the run API's key (sent as X-Journey-Key and Authorization)
  ATTND_API_KEY           the apps' static key on dev (the attendee bundle checks)
  JOURNEY_RUN             the run's token (the workflow's setup job made it)
  JOURNEY_APP, JOURNEY_DEVICE   the built Attnd.app and a booted simulator's udid
  JOURNEY_DRY_RUN         1: no simulator (Linux): a stand-in "app" built from the attendees' API, to check this
                          script, the run API and the marks against a real run
  JOURNEY_OUT             screenshots, results.json and summary.md (default build/journey)
  JOURNEY_EVENT_TIMEOUT   minutes to wait for the web participant's event (default 45)
  JOURNEY_FOLLOW_TIMEOUT  minutes to follow the web participant's console steps (default 60)

Exit code 1 when a step failed; skipped steps (what a simulator can't do) are reported, not failures.
"""
import os
import sys

# scripts/ci holds a warnings.py: keep this folder off the import path so the standard library's wins.
sys.path = [p for p in sys.path if os.path.abspath(p or '.') != os.path.dirname(os.path.abspath(__file__))]

import contextlib  # noqa: E402
import json  # noqa: E402
import queue  # noqa: E402
import re  # noqa: E402
import subprocess  # noqa: E402
import tempfile  # noqa: E402
import threading  # noqa: E402
import time  # noqa: E402
import traceback  # noqa: E402
import urllib.error  # noqa: E402
import urllib.request  # noqa: E402
from datetime import datetime, timezone  # noqa: E402
from urllib.parse import urlsplit  # noqa: E402

APP_ID, CLIP_ID = 'com.arcu.Attnd', 'com.arcu.Attnd.clip'
STATE = 'Documents/attnd-journey.json'
COMMAND = 'Documents/attnd-journey-command.json'  # JourneyProbe.commandFileName: a screen without a relaunch
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# The web participant's console steps (attnd-web journey/web/steps.py, lib.APP_CHECKED) and what an attendee's app
# must show once each is done: the screen to look at, and a check on the app's state given the web mark's detail (what
# the step changed: place, item, local_start as event-local HH:MM, words, title, primary, hidden_tab). The check also
# runs on the attendees' bundle: when the bundle no longer satisfies it, a later web step already changed it again and
# only "the app shows what the bundle says" is checked (`superseded`).
PLACE, ITEM, NOTE = 'Journey info tent', 'Journey test set', 'Journey update'  # older web participants' names


def _places(s, d):
    name = d.get('place')
    return [p for p in s['locations'] if (p['name'] == name if name else p['name'].startswith(PLACE))]


def _items(s, d):
    name = d.get('item')
    return [i for i in s['schedule'] if (i['name'] == name if name else i['name'].startswith(ITEM))]


def _local(s, value, zone):
    """An ISO start time as the event's local HH:MM."""
    from zoneinfo import ZoneInfo
    try:
        when = datetime.fromisoformat((value or '').replace('Z', '+00:00'))
        return when.astimezone(ZoneInfo(zone or 'America/Chicago')).strftime('%H:%M')
    except (ValueError, KeyError):  # an unreadable time or zone matches nothing
        return None


def _titles(s, d, suffix=''):
    title = d.get('title')
    return [n for n in s['notifications'] if (n['title'] == title if title else
                                               n['title'].startswith(NOTE) and n['title'].endswith(suffix))]


def _timed(s, d, zone):
    items = _items(s, d)
    want = d.get('local_start')
    return bool(items) and (not want or any(_local(s, i['start_time'], zone) == want for i in items))


CONSOLE = {
    'console.place_add_draft': ('places', lambda s, d, z: not _places(s, d)),  # a draft never reaches attendees
    'console.place_publish': ('places', lambda s, d, z: bool(_places(s, d))),
    'console.place_edit_and_pin': ('places', lambda s, d, z: any(
        (d.get('words') or 'lantern kits').lower() in (p['description'] + ' ' + p.get('snippet', '')).lower()
        and abs((p['latitude'] or 0) - 32.7551) < 1e-4 for p in _places(s, d))),
    'console.place_hide': ('places', lambda s, d, z: not _places(s, d)),
    'console.place_delete': ('places', lambda s, d, z: not _places(s, d)),
    'console.item_add_edit': ('schedule', _timed),
    'console.item_hide_delete': ('schedule', lambda s, d, z: not _items(s, d)),
    'console.existing_item_time': ('schedule', lambda s, d, z: _timed(s, d, z) if d.get('item') else True),
    'console.theme': ('home', lambda s, d, z: (s.get('theme_light_primary') or '').upper()
                      == (d.get('primary') or '#1B5E20').upper()),
    'console.tabs': ('home', lambda s, d, z: (d.get('hidden_tab') or 'locations') not in s['tabs']),
    'console.ask_attnd': ('places', lambda s, d, z: not d.get('words') or any(
        d['words'].lower() in (p['description'] + ' ' + p.get('snippet', '')).lower() for p in s['locations'])),
    'console.notify_now': ('updates', lambda s, d, z: bool(_titles(s, d, ')') if not d.get('title') else _titles(s, d))),
    'console.notify_scheduled': ('updates', lambda s, d, z: not _titles(s, d, '(scheduled)')),
    'console.notify_urgent': ('updates', lambda s, d, z: any(n['priority'] == 'urgent' for n in _titles(s, d, '(urgent)'))),
}
# During the event (phase 4; attnd-web docs/system/journey.md → During the event): the web's `live.*` steps. When the
# web reaches `live.offline` this phone relaunches offline (`-AttndJourneyOffline 1`: the app's network layer refuses
# every request) and posts `app.offline`; when it's done, a normal launch must catch up.
LIVE = ('live.setup', 'live.item_move', 'live.item_cancel', 'live.urgent', 'live.offline')
# The web participant is finished with attendees' content once it reaches one of these.
WEB_END = ('apps.done', 'after.health')
NAV = [('app.home', 'home'), ('app.map', 'map'), ('app.places', 'places'), ('app.schedule', 'schedule'),
       ('app.updates', 'updates'), ('app.details.place', 'place'), ('app.details.item', 'item'), ('app.heart', 'heart'),
       ('app.my_schedule', 'my-schedule'), ('app.assistant', 'assistant')]


class Skip(Exception):
    """Something a simulator can't do (or an earlier step didn't leave): reported with the reason, never a failure."""


def now():
    return datetime.now(timezone.utc).isoformat(timespec='seconds')


def http(method, url, *, body=None, headers=None, timeout=60, raw=False):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        'Content-Type': 'application/json', 'User-Agent': 'attnd-ci journey-ios/1', **(headers or {})})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            content = resp.read()
            return resp.status, content if raw else (json.loads(content) if content else None)
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()[:300].decode('utf-8', 'replace')


class RunApi:
    """The run record on dev (/journey/api/runs/<run>/…). The key goes in X-Journey-Key too: a proxy may own Authorization."""

    def __init__(self, server, key, token):
        self.base, self.key, self.token = f'{server}/journey/api/runs/{token}/', key, token
        # `reached` marks go out from a worker thread (in order), so a step doesn't wait ~1 s for one; a final mark
        # waits until they're sent.
        self.later = queue.Queue()
        threading.Thread(target=self._post_later, daemon=True).start()

    def call(self, method, path='', body=None, raw=False):
        status, data = http(method, self.base + path, body=body, raw=raw,
                            headers={'Authorization': f'Bearer {self.key}', 'X-Journey-Key': self.key})
        if status >= 400:
            raise RuntimeError(f'run API {method} {path or "/"}: HTTP {status} {data}')
        return data

    def _post_later(self):
        while True:
            step, status = self.later.get()
            try:
                self._mark(step, status)
            finally:
                self.later.task_done()

    def mark_later(self, step, status):
        self.later.put((step, status))

    def mark(self, step, status, detail=None):
        self.later.join()  # after the step's `reached`
        return self._mark(step, status, detail)

    def _mark(self, step, status, detail=None):
        try:
            return self.call('POST', 'marks/', {'participant': 'ios', 'step': step, 'status': status,
                                                'detail': detail or {}})['seq']
        except Exception as exc:  # a lost mark never fails the journey; printed for the log
            print(f'  (mark {step} {status} not saved: {exc})')
            return None


class AttendeeApi:
    """The apps' API v2 as a phone uses it, with a `ci-journey-<run>-ios-check` device id (never counted)."""

    def __init__(self, server, key, device):
        self.base, self.key, self.device = f'{server}/api/v2/', key, device

    def call(self, method, path, body=None):
        status, data = http(method, self.base + path, body=body,
                            headers={'Authorization': f'Bearer {self.key}', 'X-Device-Id': self.device})
        if status >= 400:
            raise AssertionError(f'{method} {path}: HTTP {status} {str(data)[:200]}')
        return data

    def join(self, event_id):
        return self.call('POST', f'events/{event_id}/join/', {'device_id': self.device, 'platform': 'ios',
                                                               'app_version': 'journey-ios'})

    def bundle(self, event_id):
        return self.call('GET', f'events/{event_id}/bundle/')


def shape(bundle):
    """The attendees' bundle in the probe's shape (Attnd/JourneyProbe.swift → State)."""
    ev = bundle['event']
    display = bundle.get('display') or {}
    return {
        'event': {'id': ev['id'], 'code': ev.get('event_code') or ev.get('code'), 'name': ev.get('name')},
        'content_version': bundle.get('content_version'),
        'theme_light_primary': ((ev.get('theme') or {}).get('light') or {}).get('primary'),
        'tabs': display.get('tabs') or [], 'default_tab': display.get('default_tab'),
        'locations': [{'id': p['id'], 'name': p.get('name') or '', 'snippet': p.get('snippet') or '',
                       'description': p.get('description') or '',
                       'latitude': p.get('latitude'), 'longitude': p.get('longitude')} for p in bundle.get('locations') or []],
        'schedule': [{'id': i['id'], 'name': i.get('name') or '', 'description': i.get('description') or '',
                      'start_time': i.get('start_time')} for i in bundle.get('schedule') or []],
        'notifications': [{'id': n['id'], 'title': n.get('title') or '', 'priority': n.get('priority') or 'normal'}
                          for n in bundle.get('notifications') or []],
    }


def instant(value):
    """An ISO 8601 time as a UTC minute ('Z' or an offset alike); None stays None."""
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace('Z', '+00:00')).astimezone(timezone.utc).strftime('%Y-%m-%dT%H:%M')
    except ValueError:  # an unreadable time compares as itself
        return value


def differences(app, server):
    """What the app shows that the attendees' bundle doesn't say (or the other way round); [] when they agree."""
    out = []
    if (app.get('event') or {}).get('id') != server['event']['id']:
        return [f'event {(app.get("event") or {}).get("id")} instead of {server["event"]["id"]}']
    for key in ('locations', 'schedule', 'notifications'):
        a, s = {x['id'] for x in app[key]}, {x['id'] for x in server[key]}
        if a != s:
            out.append(f'{key}: app has {len(a)} ({sorted(a - s)[:5]} extra), bundle {len(s)} ({sorted(s - a)[:5]} missing)')
    times = {i['id']: instant(i['start_time']) for i in server['schedule']}
    moved = [i['id'] for i in app['schedule'] if i['id'] in times and instant(i['start_time']) != times[i['id']]]
    if moved:
        out.append(f'start times differ for items {moved[:5]}')
    return out


# ---------------------------------------------------------------------------
# The simulator (simctl) and its stand-in for a dry run
# ---------------------------------------------------------------------------

class Simulator:
    def __init__(self, udid, app):
        self.udid, self.app, self.launches = udid, app, 0
        clips = [os.path.join(app, 'AppClips', n) for n in sorted(os.listdir(os.path.join(app, 'AppClips')))] \
            if os.path.isdir(os.path.join(app, 'AppClips')) else []
        self.clip = clips[0] if clips else ''

    def simctl(self, *args, env=None, check=True, timeout=120):
        self.screenshots_done()  # one simctl call at a time (CoreSimulator stalled with a screenshot alongside)
        started = time.monotonic()
        try:
            res = subprocess.run(['xcrun', 'simctl', *args], capture_output=True, text=True, timeout=timeout,
                                 env={**os.environ, **(env or {})})
        except subprocess.TimeoutExpired:  # a stuck simulator fails the step, never the whole participant
            raise RuntimeError(f'simctl {" ".join(args[:2])}: no answer within {timeout} s')
        took = time.monotonic() - started
        if took > 8:  # where a slow join's time goes (install, uninstall, privacy, launch)
            print(f'    (simctl {" ".join(args[:2])} took {took:.0f} s)', flush=True)
        if check and res.returncode:
            raise RuntimeError(f'simctl {" ".join(args[:2])}: {res.stderr.strip()[:300]}')
        return res.stdout.strip()

    def fresh(self, bundle):
        """Nothing of the app or the clip left on the simulator, then a clean install of `bundle`."""
        for b in (APP_ID, CLIP_ID):
            self.simctl('uninstall', self.udid, b, check=False)
        # clipserviced finishes the App Clip's uninstall on its own time and can cancel the install that follows
        # ("Uninstall requested error", IXErrorDomain 24: journey #57, Dec 21, 2026): wait and install again.
        for attempt in range(3):
            try:
                self.simctl('install', self.udid, self.clip if bundle == CLIP_ID else self.app)
                break
            except RuntimeError as exc:
                if attempt == 2 or 'IXErrorDomain' not in str(exc):
                    raise
                print(f'  (install cancelled by the simulator, again in 5 s: {str(exc)[:120]})', flush=True)
                time.sleep(5)
        # No location prompt over the screens: granted (the location itself is the device's: `locate`, once).
        # Not for the App Clip: `simctl privacy` hung on it (Dec 8, 2026).
        try:
            if bundle == APP_ID:
                self.simctl('privacy', self.udid, 'grant', 'location', bundle, check=False, timeout=30)
        except RuntimeError as exc:  # simctl timed out: a prompt may show; the probe's state doesn't depend on it
            print(f'  (location not granted: {exc})')

    def locate(self):
        """The simulator at the test festival's venue (attnd-web journey/site.py): device-wide, so once per run."""
        try:
            self.simctl('location', self.udid, 'set', '32.7539,-97.3318', check=False, timeout=30)
        except RuntimeError as exc:  # simctl timed out (it did on Dec 8, 2026): distances may be missing, nothing else
            print(f'  (location not set: {exc})')

    def container(self, bundle):
        return self.simctl('get_app_container', self.udid, bundle, 'data', check=False)

    def launch(self, bundle, prefix, args=(), env=None):
        self.launches += 1
        base = self.container(bundle)
        for name in (STATE, COMMAND):
            if base and os.path.exists(os.path.join(base, name)):
                os.remove(os.path.join(base, name))
        self.simctl('launch', '--terminate-running-process', self.udid, bundle, '-AttndJourneyDevicePrefix', prefix,
                    '-AttndJourneyLaunch', str(self.launches), *args,
                    env={f'SIMCTL_CHILD_{k}': v for k, v in (env or {}).items()})
        return str(self.launches)

    def state(self, bundle):
        base = self.container(bundle)
        try:
            with open(os.path.join(base, STATE)) as f:
                return json.load(f)
        except (OSError, ValueError):  # not written yet, or mid-write
            return None

    def command(self, bundle, command):
        """Hand the running app a command (JourneyProbe.commandFileName); False when it has no data container."""
        base = self.container(bundle)
        if not base or not os.path.isdir(base):
            return False
        path = os.path.join(base, COMMAND)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path + '.tmp', 'w') as f:
            json.dump(command, f)
        os.replace(path + '.tmp', path)  # whole: the app never reads half a command
        return True

    def openurl(self, url):
        self.simctl('openurl', self.udid, url)

    def push(self, bundle, payload):
        with tempfile.NamedTemporaryFile('w', suffix='.json', delete=False) as f:
            json.dump(payload, f)
        try:
            self.simctl('push', self.udid, bundle, f.name, timeout=30)
        finally:
            os.remove(f.name)

    def screenshot(self, path, wait=True):
        """The screen as a PNG; `wait=False`: started in the background while the step's marks go out and the next
        step starts, finished before the next simctl call (`screenshots_done`)."""
        if not wait:
            self.screenshots_done()
            self.shots.append(subprocess.Popen(['xcrun', 'simctl', 'io', self.udid, 'screenshot', '--type=png', path],
                                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
            return True
        try:
            self.simctl('io', self.udid, 'screenshot', '--type=png', path, check=False, timeout=30)
        except RuntimeError as exc:
            print(f'  (no screenshot: {exc})')
        return os.path.exists(path)

    @staticmethod
    def _finish(proc):
        try:
            proc.wait(timeout=30)
        except subprocess.TimeoutExpired:  # a stuck screenshot is dropped, never waited for longer
            proc.kill()

    def screenshots_done(self):
        shots, self.shots = getattr(self, 'shots', []), []
        for proc in shots:
            self._finish(proc)


class DrySimulator:
    """No simulator (Linux): an "app" that joins with the attendees' API and reports the bundle as the probe would.
    It checks this script, the run API and the marks against a real run; it proves nothing about the app."""

    def __init__(self, server, key):
        self.server, self.key, self.launches, self.joined, self.device = server, key, 0, {}, {}
        self.pending, self.hearts, self.clip = {}, [], 'dry'
        self.prints, self.offline, self.cached = {}, False, None  # phase 4: hearts' fingerprints, the offline launch

    def fresh(self, bundle):
        self.joined.pop(bundle, None)
        self.device[bundle] = None

    def locate(self):
        pass

    def launch(self, bundle, prefix, args=(), env=None):
        self.launches += 1
        self.device[bundle] = self.device.get(bundle) or f'{prefix}ios-{"clip-" if bundle == CLIP_ID else ""}dry'
        args = list(args)
        self.offline = '-AttndJourneyOffline' in args
        self.pending[bundle] = {'launch': str(self.launches)}
        for key in ('-AttndJourneyScanned', '-AttndJourneyOpenURL'):
            if key in args:
                self._join(bundle, args[args.index(key) + 1])
        if '-AttndJourneyScreen' in args:
            self.pending[bundle]['screen'] = args[args.index('-AttndJourneyScreen') + 1]
        return str(self.launches)

    def _join(self, bundle, url):
        m = re.search(r'join/([A-Za-z0-9_-]+)', url)
        if not m:
            return
        att = AttendeeApi(self.server, self.key, self.device[bundle])
        found = att.call('GET', f'events/lookup/?q={m.group(1)}')
        event = found.get('event') or found
        att.join(event['id'])
        self.joined[bundle] = event['id']

    def state(self, bundle):
        st = {'device_id': self.device.get(bundle), 'app_clip': bundle == CLIP_ID, 'pushes': [], 'event': None,
              'locations': [], 'schedule': [], 'notifications': [], 'tabs': [], 'my_schedule_items': list(self.hearts),
              'has_assistant': False, **self.pending.get(bundle, {})}
        if bundle in self.joined and self.offline and self.cached:
            st.update({k: v for k, v in self.cached.items() if k not in st or k in ('event', 'schedule', 'locations',
                                                                                  'notifications', 'content_version')})
            st['offline'] = True
        elif bundle in self.joined:
            st.update(shape(AttendeeApi(self.server, self.key, self.device[bundle]).bundle(self.joined[bundle])))
            self.cached = dict(st)
            screen = st.get('screen') or ''
            if screen.startswith('heart:'):
                item = next((i for i in st['schedule'] if str(i['id']) == screen[6:]), None)
                if item and item['id'] not in self.hearts:
                    self.hearts.append(item['id'])
                    self.prints[item['id']] = (item['name'], item['start_time'])
                st['my_schedule_items'] = list(self.hearts)
            items = {i['id']: i for i in st['schedule']}
            st['organizer_changes'] = [
                (f'cancelled|{name}' if i not in items else f'moved|{items[i]["name"]}|{items[i]["start_time"]}')
                for i, (name, start) in self.prints.items() if i not in items or items[i]['start_time'] != start]
            screen = st.get('screen')
            if screen == 'heart' and st['schedule']:
                self.hearts = self.hearts or [st['schedule'][0]['id']]
                st['my_schedule_items'] = list(self.hearts)
            if screen == 'assistant':
                st['screen_error'] = 'unavailable: dry run'
        return st

    def command(self, bundle, command):
        self.pending.setdefault(bundle, {}).update(screen=command['screen'], command=command['id'])
        return True

    def openurl(self, url):
        if url.startswith('attnd://'):
            self._join(APP_ID, url)

    def push(self, bundle, payload):
        self.pending.setdefault(bundle, {})['pushes'] = [{'kind': payload.get('type'), 'at': now()}]

    def screenshot(self, path, wait=True):
        return False

    def screenshots_done(self):
        pass


# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------

class Journey:
    def __init__(self, *, api, att, run, sim, out, dry):
        self.api, self.att, self.run, self.sim, self.out, self.dry = api, att, run, sim, out, dry
        self.prefix, self.results, self.n, self.push_refused = run['device_prefix'], [], 0, False
        self.real_push, self.offline = False, False  # phase 4: a real sandbox APNs token on dev; offline now
        self.commands, self.commands_ok = 0, None  # screens by command (None: not tried yet; False: the build can't)
        self.seqs = {}  # step → the seq of its final mark (app.ready's tells which web steps came before it)
        os.makedirs(os.path.join(out, 'screens'), exist_ok=True)

    @contextlib.contextmanager
    def step(self, name):
        started, facts = time.monotonic(), {}
        record = {'step': name, 'status': 'passed', 'detail': '', 'started': now(), 'facts': facts}
        print(f'▶ {name}', flush=True)
        self.api.mark_later(name, 'reached')
        try:
            yield facts
        except Skip as exc:
            record.update(status='skipped', detail=str(exc))
        except Exception as exc:
            record.update(status='failed', detail=f'{type(exc).__name__}: {str(exc)[:600]}')
        record['seconds'] = round(time.monotonic() - started, 1)
        self.n += 1
        shot = os.path.join(self.out, 'screens', f'{self.n:02d}-{name}.png')
        record['screenshot'] = os.path.relpath(shot, self.out) if self.sim.screenshot(shot, wait=False) else ''
        self.results.append(record)
        icon = {'passed': '✓', 'failed': '✗', 'skipped': '–'}[record['status']]
        print(f'  {icon} {name} {record["status"]} in {record["seconds"]} s {record["detail"][:300]}', flush=True)
        self.seqs[name] = self.api.mark(name, {'passed': 'done', 'failed': 'failed'}.get(record['status'], 'skipped'),
                                        {'seconds': record['seconds'], 'detail': record['detail'][:300],
                                         **{k: v for k, v in facts.items() if isinstance(v, (int, float, str, bool))}})

    def wait(self, bundle, check, what, timeout=45):
        """Poll the app's state until check(state) holds; the last state is in the error."""
        deadline, last = time.monotonic() + timeout, None
        while time.monotonic() < deadline:
            last = self.sim.state(bundle)
            if last and check(last):
                return last
            time.sleep(1)
        raise AssertionError(f'{what} within {timeout} s (app: event {(last or {}).get("event")}, '
                             f'screen {(last or {}).get("screen")}, error {(last or {}).get("screen_error")})')

    def launched(self, bundle, args=(), env=None):
        nonce = self.sim.launch(bundle, self.prefix, args, env)
        return self.wait(bundle, lambda s: s.get('launch') == nonce, 'the app didn\'t start', 60), nonce

    def joined(self, state):
        ev, code = state.get('event') or {}, self.run['event']['code']
        return (ev.get('code') or '').upper() == code.upper() and (state.get('device_id') or '').startswith(self.prefix)

    def open_screen(self, screen, bundle=APP_ID, relaunch=False):
        """The screen, by a command to the running app (no relaunch, ~1 s) when it has the event's latest content,
        else by a relaunch with the screen as an argument (whose launch refresh also fetches the content)."""
        if not relaunch and bundle == APP_ID and self.commands_ok is not False:
            st = self.by_command(screen)
            if st:
                return st
        _, nonce = self.launched(bundle, ['-AttndJourneyScreen', screen])
        return self.wait(bundle, lambda s: s.get('launch') == nonce and s.get('screen') == screen,
                         f'the {screen} screen wasn\'t opened', 120)

    def by_command(self, screen):
        """The screen by command, or None (the app isn't running or doesn't answer, or its content is behind)."""
        before = self.sim.state(APP_ID) or {}
        if not before.get('event'):
            return None
        self.commands += 1
        cid = f'{self.sim.launches}.{self.commands}'
        if not self.sim.command(APP_ID, {'id': cid, 'screen': screen}):
            return None
        try:
            st = self.wait(APP_ID, lambda s: s.get('command') == cid and s.get('screen') == screen,
                           f'the {screen} screen by command', 6)
        except AssertionError:
            if not self.commands_ok:  # never answered: a build without commands; relaunch from now on
                self.commands_ok = False
                print('  (the app takes no screen commands: a relaunch per screen)', flush=True)
            return None
        self.commands_ok = True
        latest = self.att.bundle(self.run['event']['id']).get('content_version') or 0
        if (st.get('content_version') or 0) < latest:
            return None  # a web edit the app hasn't fetched: the relaunch's refresh fetches it
        return st


def wait_for_event(J, minutes):
    deadline = time.monotonic() + minutes * 60
    while True:
        run = J.api.call('GET')
        if run.get('event'):
            return run
        if run.get('status') not in ('running', None):
            raise Skip(f'the run is {run.get("status")} without an event')
        web = {m['step']: m['status'] for m in run.get('marks', []) if m['participant'] == 'web'}
        if web.get('org.publish') in ('failed', 'skipped') or any(web.get(s) for s in WEB_END):
            raise Skip(f'the web participant named no event (org.publish {web.get("org.publish")})')
        if time.monotonic() > deadline:
            raise Skip(f'no event after {minutes} min')
        time.sleep(10)


def decode_qr(J, png):
    """The QR's payload: CoreImage on macOS (scripts/ci/journey_qr.swift); a dry run takes the universal link."""
    if J.dry:
        return J.run['event']['links']['qr']
    # journey.sh compiles the decoder while the app builds (JOURNEY_QR_BIN); interpreting it takes ~1 min.
    binary = os.environ.get('JOURNEY_QR_BIN', '')
    cmd = [binary, png] if binary and os.access(binary, os.X_OK) else \
        ['xcrun', 'swift', os.path.join(ROOT, 'scripts/ci/journey_qr.swift'), png]
    res = subprocess.run(cmd, capture_output=True, text=True, timeout=300)
    if res.returncode:
        raise AssertionError(f'QR decode failed: {res.stderr.strip()[:300]}')
    return res.stdout.strip()


def joins(J):
    ev = J.run['event']
    links, code = ev['links'], ev['code']
    qr_payload = ''
    with J.step('app.qr_payload') as facts:
        png = os.path.join(J.out, 'join-qr.png')
        with open(png, 'wb') as f:
            f.write(J.api.call('GET', 'qr.png', raw=True))
        qr_payload = decode_qr(J, png)
        facts['payload'] = qr_payload
        assert qr_payload == links['qr'] and f'/join/{code}'.lower() in qr_payload.lower(), \
            f'the QR says {qr_payload!r}, not the join link {links["qr"]!r}'

    # The App Clip first (the full app replaces it), then the app; the app's last join leaves it in the event.
    with J.step('app.clip.invocation'):
        # Never handed over on a simulator (every run so far: ~85 s for a skip), so not tried unless asked.
        if not os.getenv('JOURNEY_TRY_SIMULATOR_LINKS'):
            raise Skip('a simulator gives the App Clip no invocation URL (_XCAppClipURL works only from Xcode\'s run '
                       'action; Local Experiences need Settings by hand): a device checks it in phase 4')
        if not J.sim.clip:
            raise Skip('no App Clip in the build (AppClips/ is empty)')
        J.sim.fresh(CLIP_ID)
        # _XCAppClipURL is how Xcode hands a clip its invocation URL when it runs one on a simulator.
        J.launched(CLIP_ID, env={'_XCAppClipURL': links['universal']})
        try:
            J.wait(CLIP_ID, J.joined, 'the invocation URL', 15)
        except AssertionError:
            raise Skip('the simulator gave the App Clip no invocation URL: a device checks it in phase 4')
    with J.step('app.clip.join') as facts:
        if not J.sim.clip:
            raise Skip('no App Clip in the build')
        if not qr_payload:
            raise Skip('no QR payload')
        J.sim.fresh(CLIP_ID)
        J.launched(CLIP_ID, ['-AttndJourneyScanned', qr_payload])
        st = J.wait(CLIP_ID, J.joined, f'the App Clip didn\'t open {code}', 60)
        assert st.get('app_clip'), 'the state doesn\'t come from the App Clip'
        assert '-ios-clip-' in st['device_id'], f'device id {st["device_id"]}'
        facts.update(device=st['device_id'], places=len(st['locations']), items=len(st['schedule']))

    with J.step('app.join.universal') as facts:
        # An unsigned build has no associated domains, so Safari always gets the link (~110 s for a skip): not tried
        # unless asked.
        if not os.getenv('JOURNEY_TRY_SIMULATOR_LINKS'):
            raise Skip('Universal Links need a team-signed build with the associated domains (the simulator build is '
                       'unsigned, so Safari opens the link): a device checks it in phase 4')
        J.sim.fresh(APP_ID)
        J.launched(APP_ID)
        J.sim.openurl(links['universal'])
        try:
            st = J.wait(APP_ID, J.joined, 'universal link', 15)
        except AssertionError:
            raise Skip('iOS opened the link in Safari: a device checks it in phase 4')
        facts['device'] = st['device_id']
    with J.step('app.join.qr') as facts:
        if not qr_payload:
            raise Skip('no QR payload')
        J.sim.fresh(APP_ID)
        J.launched(APP_ID, ['-AttndJourneyScanned', qr_payload])
        st = J.wait(APP_ID, J.joined, f'the scanned code didn\'t open {code}', 60)
        facts['device'] = st['device_id']
    with J.step('app.join.scheme') as facts:
        J.sim.fresh(APP_ID)
        st = None
        if os.getenv('JOURNEY_TRY_SIMULATOR_LINKS'):
            # Never handed over so far (the simulator asks "Open in Attnd?" for a custom scheme and nothing taps it;
            # ~20 s each run): tried only when asked.
            J.launched(APP_ID)
            J.sim.openurl(links['scheme'])
            try:
                st = J.wait(APP_ID, J.joined, f'{links["scheme"]} didn\'t open {code}', 10)
                facts['route'] = 'simctl openurl'
            except AssertionError:
                if (J.sim.state(APP_ID) or {}).get('last_link'):
                    raise  # the app got the link and didn't join: the app's fault
                J.sim.screenshot(os.path.join(J.out, 'scheme-openurl.png'))
        if st is None:
            # The same link through the scene's own handler (the path a tap on an attnd:// link takes).
            J.launched(APP_ID, ['-AttndJourneyOpenURL', links['scheme']])
            st = J.wait(APP_ID, J.joined, f'{links["scheme"]} (as the scene\'s URL) didn\'t open {code}', 60)
            facts['route'] = 'launch argument (simctl openurl is never delivered on a simulator)'
        facts.update(device=st['device_id'], places=len(st['locations']), items=len(st['schedule']),
                     pending_tour=bool(st.get('pending_tour')))
    # Whatever happened above, the app is in the event for the rest (the scanned path needs no signing).
    st = J.sim.state(APP_ID)
    if not (st and J.joined(st)) and qr_payload:
        J.sim.fresh(APP_ID)
        J.launched(APP_ID, ['-AttndJourneyScanned', qr_payload])
        J.wait(APP_ID, J.joined, 'rejoin', 60)


def same_as_bundle(J, st, facts, timeout=30):
    """The app shows what the attendees' bundle says (after a refresh: polled until the versions agree)."""
    eid = J.run['event']['id']
    deadline = time.monotonic() + timeout
    while True:
        server = shape(J.att.bundle(eid))
        diff = differences(st, server)
        if not diff or time.monotonic() > deadline:
            break
        time.sleep(3)
        st = J.sim.state(APP_ID) or st
    facts.update(content_version=st.get('content_version') or 0, bundle_version=server['content_version'] or 0)
    assert not diff, '; '.join(diff)
    return st, server


def tour(J):
    """The app's screens, then the pushes: each a task `follow` runs while the web participant has no edit for this
    phone to check (app.ready comes right after the joins, so the web's edits don't wait for the tour)."""
    hearted = []

    def screen_step(name, screen):
        with J.step(name) as facts:
            # My schedule after a relaunch (the hearts must survive one); the other screens by command when they can.
            st = J.open_screen(screen, relaunch=screen == 'my-schedule')
            facts['opened_by'] = 'relaunch' if st.get('command') is None or screen == 'my-schedule' else 'command'
            err = st.get('screen_error')
            if err and screen == 'assistant':
                raise Skip(f'Ask Attnd {err}')
            if err and 'isn\'t one of the event\'s tabs' in err:
                raise Skip(err)
            assert not err, err
            try:
                st, _ = same_as_bundle(J, st, facts)
            except AssertionError:  # a web edit landed while the screen opened: the relaunch's refresh, once more
                facts['reopened'] = True
                st, _ = same_as_bundle(J, J.open_screen(screen, relaunch=True), facts)
            facts['tab'] = st.get('selected_tab') or ''
            if screen == 'heart':
                assert st['my_schedule_items'], 'My schedule is empty after the heart'
                hearted[:] = st['my_schedule_items']
                facts['hearted'] = ','.join(map(str, hearted))
            if screen == 'my-schedule':
                if not hearted:
                    raise Skip('nothing was hearted')
                assert set(hearted) <= set(st['my_schedule_items']), \
                    f'My schedule lost {set(hearted) - set(st["my_schedule_items"])} after a relaunch'

    tasks, pending = [], list(NAV)
    while pending:
        name, screen = pending.pop(0)
        if screen == 'heart':  # the heart and My schedule back to back: no edit between them
            nxt = pending.pop(0)
            tasks.append(lambda a=(name, screen), b=nxt: (screen_step(*a), screen_step(*b)))
        else:
            tasks.append(lambda a=(name, screen): screen_step(*a))
    tasks.append(lambda: pushes(J))
    return tasks


def device_row(J, suffix):
    """This run's device as dev has it (run API inspect → devices: whether it has a token, never the token)."""
    rows = J.api.call('GET', 'inspect/').get('devices', [])
    return next((d for d in rows if d['device'] == suffix), None)


def pushes(J):
    eid = J.run['event']['id']
    with J.step('app.push.token') as facts:
        # Phase 4: a signed simulator build (journey.sh) with aps-environment can get a real sandbox APNs token on an
        # Apple-silicon Mac; dev then pushes to it (attnd-web events/push.py `journey_pushes`, the sandbox host).
        try:
            st = J.wait(APP_ID, lambda s: s.get('push_registration'), 'an APNs answer', 30) if not J.dry else {}
        except AssertionError:  # an older build (no field) or APNs never answered
            st = J.sim.state(APP_ID) or {}
        got = (st or {}).get('push_registration') or ('dry run' if J.dry else 'no answer in 30 s')
        facts.update(registration=got, signed=os.getenv('JOURNEY_SIGNED', ''))
        if got != 'token':
            raise Skip(f'no APNs token on this simulator ({got}): content pushes by simctl, as before')
        row = device_row(J, (st.get('device_id') or '').removeprefix(J.prefix))
        facts['server'] = str(row)
        assert row and row.get('push_token'), f'the app has a token but dev has none for its device: {row}'
        J.real_push = True
    with J.step('app.push.content_updated') as facts:
        J.open_screen('home')
        version = J.att.bundle(eid)['content_version']
        try:
            J.sim.push(APP_ID, {'aps': {'content-available': 1}, 'type': 'content_updated', 'event_id': eid,
                                'content_version': version, 'jitter_ms': 0})
        except RuntimeError as exc:
            J.push_refused = True  # the console steps go straight to the relaunch refresh
            raise Skip(f'simctl refused the silent push ({str(exc)[-160:]}): real APNs on a device in phase 4')
        st = J.wait(APP_ID, lambda s: any(p['kind'] == 'content_updated' for p in s.get('pushes', [])),
                    'the silent push didn\'t reach the app', 30)
        facts['content_version'] = st.get('content_version') or 0
    with J.step('app.push.notification'):
        # simctl can't grant notification permission, so an alert push is never handed to the app (every run so far):
        # not tried unless asked.
        if J.push_refused or not os.getenv('JOURNEY_TRY_SIMULATOR_LINKS'):
            raise Skip('no notification permission on the simulator (simctl can\'t grant it), so an alert push never '
                       'reaches the app: real APNs on a device in phase 4')
        try:
            J.sim.push(APP_ID, {'aps': {'alert': {'title': 'Journey push check', 'body': 'simctl push'}},
                                'type': 'notification', 'event_id': eid})
            J.wait(APP_ID, lambda s: any(p['kind'] == 'notification' for p in s.get('pushes', [])), 'alert', 20)
        except (RuntimeError, AssertionError):
            raise Skip('the alert push wasn\'t handed to the app: real APNs on a device in phase 4')


def refresh(J, step, screen):
    """After a web console step: a content_updated push (as the server would send), then the step's screen."""
    eid = J.run['event']['id']
    version = J.att.bundle(eid)['content_version']
    st, via = J.sim.state(APP_ID) or {}, 'none'
    if (st.get('content_version') or 0) < (version or 0) and J.real_push:
        try:  # dev's own content_updated push (real APNs, sandbox): nothing sent from here
            J.wait(APP_ID, lambda s: (s.get('content_version') or 0) >= version, 'the APNs push refresh', 30)
            return J.open_screen(screen), 'apns'
        except AssertionError:  # it didn't land in time: simctl as before
            via = 'none'
    if (st.get('content_version') or 0) < (version or 0) and not J.push_refused:
        try:
            J.sim.push(APP_ID, {'aps': {'content-available': 1}, 'type': 'content_updated', 'event_id': eid,
                                'content_version': version, 'jitter_ms': 0})
            J.wait(APP_ID, lambda s: (s.get('content_version') or 0) >= version, 'push refresh', 25)
            via = 'push'
        except (AssertionError, RuntimeError):  # simctl refused the push, or it didn't land
            via = 'relaunch'  # the foreground refresh of the relaunch below
    st = J.open_screen(screen, relaunch=via == 'relaunch')
    if via == 'relaunch':
        st = J.wait(APP_ID, lambda s: (s.get('content_version') or 0) >= version, 'the relaunch\'s refresh', 30)
    return st, via


def check_step(J, m, *, late, fresh):
    """One web console step: the app equal to the bundle plus the step's own check. `late`: the step was done before
    this phone posted app.ready, so the app is checked as it is now (one refresh for all of them, `fresh`)."""
    screen, check = CONSOLE[m['step']]
    with J.step(m['step']) as facts:
        if m['status'] != 'done':
            raise Skip(f'the web step {m["status"]}: {(m.get("detail") or {}).get("detail", "")[:200]}')
        if late:
            facts['late'] = True  # made before this phone was ready: checked against the latest state
            if not fresh:
                fresh.append(refresh(J, m['step'], 'home'))
            st, via = J.sim.state(APP_ID) or fresh[0][0], 'late'
        else:
            st, via = refresh(J, m['step'], screen)
        facts['refreshed_by'] = via
        try:
            st, server = same_as_bundle(J, st, facts)
        except AssertionError:
            if not late:
                raise
            st, _ = refresh(J, m['step'], 'home')  # the web made another edit meanwhile: once more
            st, server = same_as_bundle(J, st, facts)
        detail, zone = m.get('detail') or {}, J.run['event'].get('time_zone')
        if check(server, detail, zone):
            assert check(st, detail, zone), f'the app doesn\'t show {m["step"]} (screen {screen}; {detail})'
        else:
            facts['superseded'] = True  # a later web step changed it again before the app looked


def _local_hhmm(iso, zone):
    return _local({}, iso, zone)


def go_offline(J):
    """The web reached live.offline: relaunch with the app's network refused; the event must open from storage."""
    eid = J.run['event']['id']
    with J.step('app.offline') as facts:
        truth = shape(J.att.bundle(eid))
        _, nonce = J.launched(APP_ID, ['-AttndJourneyOffline', '1'])
        st = J.wait(APP_ID, lambda s: s.get('launch') == nonce and J.joined(s) and s.get('offline'),
                    'the event opened offline', 60)
        J.offline = True
        facts.update(offline=bool(st.get('offline')), content_version=st.get('content_version') or 0)
        names = {i['name'] for i in st.get('schedule', [])}
        missing = [i['name'] for i in truth['schedule'] if i['name'] not in names][:3]
        assert not missing, f'the stored event lacks {missing}'


# Live changes this phone sees only as they happen: the hearts of live.setup, then My schedule's organizer changes.
LIVE_AS_THEY_HAPPEN = ('live.setup', 'live.item_move', 'live.item_cancel')


def live_check(J, m, late=False):
    step, d = m['step'], m.get('detail') or {}
    eid, zone = J.run['event']['id'], J.run['event'].get('time_zone')
    with J.step(step) as facts:
        if m['status'] != 'done':
            raise Skip(f'the web step {m["status"]}: {(m.get("detail") or {}).get("detail", "")[:200]}')
        if late and step in LIVE_AS_THEY_HAPPEN:
            # The simulator was ready after the web made this change (a slow macOS runner: journey 49195239192 booted
            # for 6 min and built for 6, then found one live item already cancelled). Like a late console step it
            # can't be seen as it happened; the urgent one and offline are still checked (state).
            facts['late'] = True
            if step == 'live.setup':
                J.live_unhearted = True
            raise Skip('late: the web made this live change before this phone was ready')
        if step in ('live.item_move', 'live.item_cancel') and getattr(J, 'live_unhearted', False):
            # live.setup came before this phone was ready, so it never hearted the live items, and My schedule's
            # organizer changes (only for hearted items) can't show them (journey 49383002467: setup late, then
            # both checks failed on an empty list). The item's own state is the console checks' business.
            facts['late'] = True
            raise Skip('live.setup was late: the live items were never hearted on this phone')
        if step == 'live.offline':
            if not J.offline:
                raise Skip('the web finished the offline step before this phone went offline')
            # Back online: a normal launch (the foreground refresh) catches up on what changed meanwhile.
            _, nonce = J.launched(APP_ID)
            J.offline = False
            st = J.wait(APP_ID, lambda s: s.get('launch') == nonce and not s.get('offline') and any(
                n['title'] == d.get('title') for n in s.get('notifications', [])), 'the offline edits after the launch', 60)
            facts['renamed'] = any(i['name'] == d.get('item') for i in st.get('schedule', []))
            assert facts['renamed'], f'{d.get("item")!r} (renamed offline) isn\'t in the app'
            facts['via'] = 'relaunch'
            return
        st, via = refresh(J, step, 'schedule')
        facts['refreshed_by'] = via
        if step == 'live.setup':
            ids = [i['id'] for i in J.att.bundle(eid)['schedule'] if i['name'] in (d.get('now_item'), d.get('soon_item'))]
            assert len(ids) == 2, f'the live items aren\'t both in the bundle: {ids}'
            for item_id in ids:
                J.open_screen(f'heart:{item_id}')
            st = J.wait(APP_ID, lambda s: set(ids) <= set(s.get('my_schedule_items', [])),
                        'both live items in My schedule', 20)
        elif step == 'live.item_move':
            want, mine = f'moved|{d.get("item")}|', f'|{d.get("item")}'
            try:
                st = J.wait(APP_ID, lambda s: any(c.startswith(want) and _local_hhmm(c.split('|')[2], zone) == d.get('local_start')
                                                  for c in s.get('organizer_changes', [])), f'"{d.get("item")} moved"', 30)
            except AssertionError:  # once more after a relaunch (its foreground refresh), with what the app had
                st, facts['refreshed_by'] = J.open_screen('schedule', relaunch=True), 'relaunch'
                st = J.wait(APP_ID, lambda s: any(c.startswith(want) and _local_hhmm(c.split('|')[2], zone) == d.get('local_start')
                                                  for c in s.get('organizer_changes', [])),
                            f'"{d.get("item")} moved" (organizer changes: '
                            f'{[c for c in (J.sim.state(APP_ID) or {}).get("organizer_changes", []) if mine in c]})', 30)
        elif step == 'live.item_cancel':
            st = J.wait(APP_ID, lambda s: f'cancelled|{d.get("item")}' in s.get('organizer_changes', []),
                        f'"{d.get("item")} was cancelled"', 30)
        elif step == 'live.urgent':
            st = J.wait(APP_ID, lambda s: any(n['title'] == d.get('title') and n['priority'] == 'urgent'
                                              for n in s.get('notifications', [])), 'the urgent announcement', 30)
            facts['pushes'] = ','.join(p['kind'] for p in st.get('pushes', [])[-3:])
        la = st.get('live_activity')
        facts['live_activity'] = (f'now {la.get("now")} · next {la.get("next")}' + (f' · urgent {la["urgent"]}'
                                  if la.get('urgent') else '')) if la else 'none'
        if la and step == 'live.item_cancel':
            assert la.get('now') != d.get('item'), f'the Live Activity still shows {d.get("item")} as now'


def follow(J, minutes, tasks=()):
    """Check each web console step as it is done; meanwhile (nothing to check) run the tour's tasks. Steps the web
    finished before this phone's app.ready are checked late, against the latest state."""
    tasks = list(tasks)
    ready_seq = J.seqs.get('app.ready') or 0
    deadline, since, done = time.monotonic() + minutes * 60, 0, set()
    while time.monotonic() < deadline:
        data = J.api.call('GET', f'marks/?since={since}')
        marks = data.get('marks', [])
        since = max([since] + [m['seq'] for m in marks])
        finished, checked, fresh = False, False, []
        for m in sorted(marks, key=lambda m: m['seq']):
            if m['participant'] != 'web':
                continue
            if m['step'] in WEB_END:  # reached is enough: the web participant now waits for participant.done
                finished = True
            if m['step'] == 'live.offline' and m['status'] == 'reached' and 'app.offline' not in done:
                done.add('app.offline')
                go_offline(J)
                checked = True
            if (m['step'] not in CONSOLE and m['step'] not in LIVE) or m['status'] == 'reached' or m['step'] in done:
                continue
            done.add(m['step'])
            if m['step'] in LIVE:
                live_check(J, m, late=bool(ready_seq) and m['seq'] < ready_seq)
            else:
                check_step(J, m, late=bool(ready_seq) and m['seq'] < ready_seq, fresh=fresh)
            checked = True
        if finished or data.get('status') not in ('running', None):
            break
        if tasks and not checked:
            tasks.pop(0)()  # the web has nothing for this phone right now: the next screen of the tour
        elif not checked:
            time.sleep(1)
    else:
        print(f'Stopped following after {minutes} min')
    for task in tasks:  # the tour's rest, if the web finished first
        task()


def summary(J, started):
    J.sim.screenshots_done()
    for r in J.results:  # a background screenshot that never landed
        if r.get('screenshot') and not os.path.exists(os.path.join(J.out, r['screenshot'])):
            r['screenshot'] = ''
    totals = {s: sum(r['status'] == s for r in J.results) for s in ('passed', 'failed', 'skipped')}
    lines = [f'## iOS participant · run `{J.run["run"]}`', '',
             f'{totals["passed"]} passed · {totals["failed"]} failed · {totals["skipped"]} skipped · '
             f'{round((time.monotonic() - started) / 60, 1)} min{" · DRY RUN (no simulator)" if J.dry else ""}', '',
             '| Step | Result | s | Detail |', '|---|---|---|---|']
    for r in J.results:
        lines.append(f'| `{r["step"]}` | {r["status"]} | {r["seconds"]} | {r["detail"][:160].replace("|", "/")} |')
    with open(os.path.join(J.out, 'summary.md'), 'w') as f:
        f.write('\n'.join(lines) + '\n')
    with open(os.path.join(J.out, 'results.json'), 'w') as f:
        json.dump({'run': J.run['run'], 'dry_run': J.dry, 'totals': totals, 'steps': J.results}, f, indent=1)
    return totals


def main():
    server = (os.getenv('JOURNEY_SERVER') or 'https://dev.attnd.app').rstrip('/')
    if (urlsplit(server).hostname or '') in ('attnd.app', 'www.attnd.app'):
        sys.exit('Refused: the customer journey runs against dev only.')
    key, api_key, token = os.getenv('JOURNEY_CI_KEY', ''), os.getenv('ATTND_API_KEY', ''), os.getenv('JOURNEY_RUN', '')
    if not (key and api_key and token):
        sys.exit('Set JOURNEY_CI_KEY, ATTND_API_KEY and JOURNEY_RUN.')
    dry = os.getenv('JOURNEY_DRY_RUN', '') in ('1', 'true')
    out = os.path.abspath(os.getenv('JOURNEY_OUT') or os.path.join(ROOT, 'build', 'journey'))
    api = RunApi(server, key, token)
    run = api.call('GET')
    sim = DrySimulator(server, api_key) if dry else Simulator(os.environ['JOURNEY_DEVICE'], os.environ['JOURNEY_APP'])
    J = Journey(api=api, att=AttendeeApi(server, api_key, f'{run["device_prefix"]}ios-check'), run=run, sim=sim,
                out=out, dry=dry)
    started = time.monotonic()
    print(f'Run {token} on {server}{" (dry run)" if dry else ""}; waiting for the web participant\'s event')
    with J.step('app.wait_event') as facts:
        J.run = wait_for_event(J, float(os.getenv('JOURNEY_EVENT_TIMEOUT') or 45))
        facts.update(code=J.run['event']['code'], event_id=J.run['event']['id'])
    if J.run.get('event'):
        try:
            J.att.join(J.run['event']['id'])
            J.sim.locate()
            joins(J)
            # Ready right after the joins: the web's edits (and its wait for this phone) start sooner; the tour of the
            # screens and the pushes run between the edits (`follow`).
            with J.step('app.ready') as facts:
                st = J.sim.state(APP_ID) or {}
                assert J.joined(st), f'the app isn\'t in {J.run["event"]["code"]}'
                facts['device'] = st.get('device_id', '')
            follow(J, float(os.getenv('JOURNEY_FOLLOW_TIMEOUT') or 60), tour(J))
        except Exception as exc:  # the web participant must not wait for marks that never come
            crashed = f'{type(exc).__name__}: {str(exc)[:300]}'
            traceback.print_exc()
            if not any(r['step'] == 'app.ready' for r in J.results):
                api.mark('app.ready', 'failed', {'detail': crashed})
            J.results.append({'step': 'participant', 'status': 'failed', 'detail': crashed, 'seconds': 0,
                              'facts': {}, 'screenshot': ''})
    totals = summary(J, started)
    # The participant-done mark the web participant waits for before after.health.
    api.mark('participant.done', 'done' if not totals['failed'] else 'failed', {**totals, 'dry_run': dry})
    print(f'{totals} → {out}/summary.md')
    return 1 if totals['failed'] else 0


if __name__ == '__main__':
    sys.exit(main())
