#!/usr/bin/env python3
"""Minimaler IMAP4rev1- + SMTP-Testserver für die Integrationstests von angaro_core.

Unterstützt: LOGIN, CAPABILITY, LIST, SELECT, NOOP, (UID) FETCH, UID STORE,
UID SEARCH, UID MOVE/COPY, UID EXPUNGE, EXPUNGE, APPEND, CREATE, RENAME, IDLE, LOGOUT.
SMTP-Mails werden an den INBOX der IMAP-Seite zugestellt.

Steuerung über eine HTTP-ähnliche Mini-Schnittstelle auf dem Control-Port:
  "INJECT <mailbox>\n<raw message>" legt eine Nachricht ab (z. B. für IDLE-Tests).
  "SETFLAG <mailbox> <uid> <flag>" setzt serverseitig ein Flag.
  "DELETE <mailbox> <uid>" entfernt eine Nachricht serverseitig.

Aufruf: fake_mail_server.py <imap_port> <smtp_port> <control_port>
"""
import email
import email.utils
import re
import select
import socket
import sys
import threading
import time

LOCK = threading.RLock()
CHANGED = threading.Condition(LOCK)


class Msg:
    def __init__(self, uid, raw, flags=None):
        self.uid = uid
        self.raw = raw if isinstance(raw, bytes) else raw.encode()
        self.raw = self.raw.replace(b'\r\n', b'\n').replace(b'\n', b'\r\n')
        self.flags = set(flags or [])
        self.date = time.strftime('%d-%b-%Y %H:%M:%S +0000', time.gmtime())


class Box:
    def __init__(self, name, attrs=''):
        self.name = name
        self.attrs = attrs
        self.uidvalidity = 1000 + len(name)
        self.uidnext = 1
        self.msgs = []

    def add(self, raw, flags=None):
        m = Msg(self.uidnext, raw, flags)
        self.uidnext += 1
        self.msgs.append(m)
        return m


BOXES = {
    'INBOX': Box('INBOX'),
    'Sent': Box('Sent', '\\Sent'),
    'Trash': Box('Trash', '\\Trash'),
}


def q(s):
    if s is None:
        return 'NIL'
    s = s.replace('\\', '\\\\').replace('"', '\\"').replace('\r', '').replace('\n', ' ')
    return '"%s"' % s


def addr_list(value):
    if not value:
        return 'NIL'
    out = []
    for name, addr in email.utils.getaddresses([value]):
        local, _, host = addr.partition('@')
        out.append('(%s NIL %s %s)' % (q(name) if name else 'NIL', q(local), q(host)))
    return '(' + ''.join(out) + ')'


def envelope(m):
    p = email.message_from_bytes(m.raw)
    h = lambda k: p.get(k)
    frm = addr_list(h('From'))
    return '(%s %s %s %s %s %s %s %s %s %s)' % (
        q(h('Date')), q(h('Subject')), frm, frm,
        addr_list(h('Reply-To')) if h('Reply-To') else frm,
        addr_list(h('To')), addr_list(h('Cc')), addr_list(h('Bcc')),
        q(h('In-Reply-To')), q(h('Message-ID')))


def bodystructure(m):
    p = email.message_from_bytes(m.raw)

    def part(x):
        if x.is_multipart():
            return '(' + ''.join(part(s) for s in x.get_payload()) + ' %s)' % q(x.get_content_subtype().upper())
        main, sub = x.get_content_maintype().upper(), x.get_content_subtype().upper()
        payload = x.get_payload() or ''
        size = len(payload.encode() if isinstance(payload, str) else payload)
        cs = x.get_content_charset() or 'us-ascii'
        enc = (x.get('Content-Transfer-Encoding') or '7bit').upper()
        disp = x.get_content_disposition()
        fname = x.get_filename()
        dispstr = 'NIL'
        if disp:
            dispstr = '(%s %s)' % (q(disp.upper()), '(%s %s)' % (q('FILENAME'), q(fname)) if fname else 'NIL')
        base = '(%s %s (%s %s) NIL NIL %s %d' % (q(main), q(sub), q('CHARSET'), q(cs), q(enc), size)
        if main == 'TEXT':
            base += ' %d' % payload.count('\n')
        return base + ' NIL %s NIL)' % dispstr
    return part(p)


def parse_set(spec, maxval):
    out = set()
    for piece in spec.split(','):
        if ':' in piece:
            a, b = piece.split(':')
            a = maxval if a == '*' else int(a)
            b = maxval if b == '*' else int(b)
            lo, hi = min(a, b), max(a, b)
            out.update(range(lo, hi + 1))
        else:
            out.add(maxval if piece == '*' else int(piece))
    return out


class Conn(threading.Thread):
    def __init__(self, sock):
        super().__init__(daemon=True)
        self.s = sock
        self.f = sock.makefile('rb')
        self.box = None
        self.known_exists = 0

    def send(self, line):
        data = line if isinstance(line, bytes) else line.encode()
        self.s.sendall(data + b'\r\n')

    def readline(self):
        line = self.f.readline()
        if not line:
            raise EOFError
        # Literale {n}
        m = re.search(rb'\{(\d+)\}\r\n$', line)
        if m:
            self.send('+ Ready')
            lit = self.f.read(int(m.group(1)))
            rest = self.readline_raw()
            return line[:m.start()] + b'\x00LIT\x00' + lit.replace(b'\x00', b'') + b'\x00' + rest
        return line.rstrip(b'\r\n')

    def readline_raw(self):
        return self.f.readline().rstrip(b'\r\n')

    def run(self):
        try:
            self.send('* OK [CAPABILITY IMAP4rev1 IDLE MOVE UIDPLUS] Fake ready')
            while True:
                line = self.readline()
                if not self.handle(line):
                    break
        except (EOFError, ConnectionError, OSError):
            pass
        finally:
            try:
                self.s.close()
            except OSError:
                pass

    def report_exists(self):
        if self.box and len(self.box.msgs) != self.known_exists:
            self.known_exists = len(self.box.msgs)
            self.send('* %d EXISTS' % self.known_exists)

    def handle(self, line):
        literal = None
        if b'\x00LIT\x00' in line:
            head, rest = line.split(b'\x00LIT\x00', 1)
            literal, _ = rest.split(b'\x00', 1)
            line = head
        text = line.decode('utf-8', 'replace')
        parts = text.split(' ', 2)
        tag = parts[0]
        cmd = parts[1].upper() if len(parts) > 1 else ''
        args = parts[2] if len(parts) > 2 else ''
        with LOCK:
            if cmd == 'CAPABILITY':
                self.send('* CAPABILITY IMAP4rev1 IDLE MOVE UIDPLUS AUTH=XOAUTH2')
                self.send('%s OK done' % tag)
            elif cmd == 'LOGIN':
                user, pw = [a.strip('"') for a in re.findall(r'"[^"]*"|\S+', args)][:2]
                if pw == 'secret':
                    self.send('%s OK [CAPABILITY IMAP4rev1 IDLE MOVE UIDPLUS] logged in' % tag)
                else:
                    self.send('%s NO [AUTHENTICATIONFAILED] Invalid credentials' % tag)
            elif cmd == 'AUTHENTICATE':
                # XOAUTH2 („Mit Google/Microsoft anmelden“), Token „good-token“ gilt
                import base64
                parts = args.split()
                data = base64.b64decode(parts[1]).decode() if len(parts) > 1 else ''
                if parts and parts[0].upper() == 'XOAUTH2' and 'auth=Bearer good-token' in data:
                    self.send('%s OK [CAPABILITY IMAP4rev1 IDLE MOVE UIDPLUS] authenticated' % tag)
                else:
                    self.send('%s NO [AUTHENTICATIONFAILED] Invalid credentials' % tag)
            elif cmd == 'LIST':
                for b in BOXES.values():
                    self.send('* LIST (\\HasNoChildren%s) "/" %s' % ((' ' + b.attrs) if b.attrs else '', q(b.name)))
                self.send('%s OK LIST done' % tag)
            elif cmd in ('SELECT', 'EXAMINE'):
                name = args.strip().strip('"')
                b = BOXES.get(name)
                if not b:
                    self.send('%s NO no such mailbox' % tag)
                else:
                    self.box = b
                    self.known_exists = len(b.msgs)
                    self.send('* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)')
                    self.send('* %d EXISTS' % len(b.msgs))
                    self.send('* 0 RECENT')
                    self.send('* OK [UIDVALIDITY %d] ok' % b.uidvalidity)
                    self.send('* OK [UIDNEXT %d] ok' % b.uidnext)
                    self.send('%s OK [READ-WRITE] SELECT completed' % tag)
            elif cmd == 'NOOP':
                self.report_exists()
                self.send('%s OK NOOP' % tag)
            elif cmd == 'IDLE':
                self.idle(tag)
            elif cmd == 'LOGOUT':
                self.send('* BYE bye')
                self.send('%s OK LOGOUT' % tag)
                return False
            elif cmd == 'FETCH':
                self.fetch(tag, args, uid_mode=False)
            elif cmd == 'APPEND':
                m = re.match(r'"?([^"\s]+)"?\s*(\(([^)]*)\))?', args)
                b = BOXES[m.group(1)]
                flags = (m.group(3) or '').split()
                nm = b.add(literal, flags)
                CHANGED.notify_all()
                self.send('%s OK [APPENDUID %d %d] APPEND done' % (tag, b.uidvalidity, nm.uid))
            elif cmd == 'CREATE':
                name = args.strip().strip('"')
                if name in BOXES:
                    self.send('%s NO [ALREADYEXISTS] exists' % tag)
                else:
                    BOXES[name] = Box(name)
                    self.send('%s OK CREATE done' % tag)
            elif cmd == 'RENAME':
                old, new = [a.strip('"') for a in re.findall(r'"[^"]*"|\S+', args)][:2]
                if old not in BOXES or new in BOXES:
                    self.send('%s NO cannot rename' % tag)
                else:
                    b = BOXES.pop(old)
                    b.name = new
                    BOXES[new] = b
                    self.send('%s OK RENAME done' % tag)
            elif cmd == 'EXPUNGE':
                self.expunge(tag, None)
            elif cmd == 'UID':
                sub, _, rest = args.partition(' ')
                sub = sub.upper()
                if sub == 'FETCH':
                    self.fetch(tag, rest, uid_mode=True)
                elif sub == 'STORE':
                    self.store(tag, rest)
                elif sub == 'SEARCH':
                    self.search(tag, rest)
                elif sub in ('MOVE', 'COPY'):
                    self.copy(tag, rest, move=(sub == 'MOVE'))
                elif sub == 'EXPUNGE':
                    self.expunge(tag, rest.strip())
                else:
                    self.send('%s BAD unsupported UID %s' % (tag, sub))
            else:
                self.send('%s BAD unsupported %s' % (tag, cmd))
        return True

    def idle(self, tag):
        self.send('+ idling')
        while True:
            LOCK.release()
            try:
                ready, _, _ = select.select([self.s], [], [], 0.2)
            finally:
                LOCK.acquire()
            if ready:
                line = self.f.readline()
                if not line:
                    raise EOFError
                if line.strip().upper() == b'DONE':
                    break
            self.report_exists()
        self.send('%s OK IDLE terminated' % tag)

    def select_msgs(self, spec, uid_mode):
        b = self.box
        if uid_mode:
            maxuid = b.msgs[-1].uid if b.msgs else 0
            wanted = parse_set(spec, maxuid)
            return [(i + 1, m) for i, m in enumerate(b.msgs) if m.uid in wanted]
        wanted = parse_set(spec, len(b.msgs))
        return [(i + 1, m) for i, m in enumerate(b.msgs) if (i + 1) in wanted]

    def fetch(self, tag, args, uid_mode):
        spec, _, items = args.partition(' ')
        items = items.strip().upper()
        if items.startswith('(') and items.endswith(')'):
            items = items[1:-1]
        for seq, m in self.select_msgs(spec, uid_mode):
            out = [b'UID %d' % m.uid]
            if 'FLAGS' in items.split() or 'FLAGS' in items:
                out.append(('FLAGS (%s)' % ' '.join(sorted(m.flags))).encode())
            if 'RFC822.SIZE' in items:
                out.append(b'RFC822.SIZE %d' % len(m.raw))
            if 'INTERNALDATE' in items:
                out.append(('INTERNALDATE "%s"' % m.date).encode())
            if 'ENVELOPE' in items:
                out.append(('ENVELOPE ' + envelope(m)).encode())
            if 'BODYSTRUCTURE' in items:
                out.append(('BODYSTRUCTURE ' + bodystructure(m)).encode())
            hf = re.search(r'BODY\.PEEK\[HEADER\.FIELDS \(([^)]*)\)\]', items)
            if hf:
                wanted = [w.lower() for w in hf.group(1).split()]
                head = m.raw.split(b'\r\n\r\n', 1)[0].decode('utf-8', 'replace')
                lines, cur = [], None
                for line in head.split('\r\n'):
                    if line[:1] in (' ', '\t') and cur is not None:
                        cur.append(line)
                        continue
                    cur = None
                    name = line.split(':', 1)[0].strip().lower()
                    if name in wanted:
                        cur = [line]
                        lines.append(cur)
                block = ('\r\n'.join('\r\n'.join(c) for c in lines) + '\r\n\r\n').encode()
                out.append(b'BODY[HEADER.FIELDS (' + hf.group(1).encode() + b')] {%d}\r\n' % len(block) + block)
            if 'BODY.PEEK[]' in items or 'BODY[]' in items:
                out.append(b'BODY[] {%d}\r\n' % len(m.raw) + m.raw)
                if 'BODY[]' in items and 'PEEK' not in items:
                    m.flags.add('\\Seen')
            self.s.sendall(b'* %d FETCH (' % seq + b' '.join(out) + b')\r\n')
        self.send('%s OK FETCH done' % tag)

    def store(self, tag, args):
        spec, op, flags = args.split(' ', 2)
        flags = flags.strip('()').split()
        silent = '.SILENT' in op.upper()
        for seq, m in self.select_msgs(spec, True):
            if op.startswith('+'):
                m.flags.update(flags)
            elif op.startswith('-'):
                m.flags.difference_update(flags)
            else:
                m.flags = set(flags)
            if not silent:
                self.send('* %d FETCH (UID %d FLAGS (%s))' % (seq, m.uid, ' '.join(sorted(m.flags))))
        self.send('%s OK STORE done' % tag)

    def search(self, tag, args):
        m = re.search(r'UID (\S+)', args, re.I)
        b = self.box
        maxuid = b.msgs[-1].uid if b.msgs else 0
        if m:
            wanted = parse_set(m.group(1), maxuid)
            uids = [x.uid for x in b.msgs if x.uid in wanted]
        elif 'UNSEEN' in args.upper():
            uids = [x.uid for x in b.msgs if '\\Seen' not in x.flags]
        else:
            uids = [x.uid for x in b.msgs]
        self.send('* SEARCH' + ''.join(' %d' % u for u in uids))
        self.send('%s OK SEARCH done' % tag)

    def copy(self, tag, args, move):
        spec, target = args.split(' ', 1)
        target = BOXES[target.strip().strip('"')]
        sel = self.select_msgs(spec, True)
        src_uids, dst_uids = [], []
        for _, m in sel:
            nm = target.add(m.raw, set(m.flags))
            src_uids.append(str(m.uid))
            dst_uids.append(str(nm.uid))
        self.send('* OK [COPYUID %d %s %s] done' % (target.uidvalidity, ','.join(src_uids), ','.join(dst_uids)))
        if move:
            for seq, m in sorted(sel, key=lambda x: -x[0]):
                self.box.msgs.remove(m)
                self.send('* %d EXPUNGE' % seq)
            self.known_exists = len(self.box.msgs)
        CHANGED.notify_all()
        self.send('%s OK %s done' % (tag, 'MOVE' if move else 'COPY'))

    def expunge(self, tag, spec):
        b = self.box
        maxuid = b.msgs[-1].uid if b.msgs else 0
        allowed = parse_set(spec, maxuid) if spec else None
        for i in range(len(b.msgs) - 1, -1, -1):
            m = b.msgs[i]
            if '\\Deleted' in m.flags and (allowed is None or m.uid in allowed):
                del b.msgs[i]
                self.send('* %d EXPUNGE' % (i + 1))
        self.known_exists = len(b.msgs)
        self.send('%s OK EXPUNGE done' % tag)


def serve(port, handler):
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(('127.0.0.1', port))
    srv.listen(20)
    while True:
        c, _ = srv.accept()
        handler(c)


def control(c):
    data = b''
    c.settimeout(2)
    try:
        while True:
            chunk = c.recv(65536)
            if not chunk:
                break
            data += chunk
    except socket.timeout:
        pass
    head, _, body = data.partition(b'\n')
    words = head.decode().split()
    with LOCK:
        if words[0] == 'INJECT':
            BOXES.setdefault(words[1], Box(words[1])).add(body)
        elif words[0] == 'SETFLAG':
            for m in BOXES[words[1]].msgs:
                if m.uid == int(words[2]):
                    m.flags.add(words[3])
        elif words[0] == 'POPINJECT':
            raw = body.replace(b'\r\n', b'\n').replace(b'\n', b'\r\n')
            POP.append((words[1], raw))
        elif words[0] == 'POPSTATE':
            c.sendall(('OK %s | %s\n' % (','.join(u for u, _ in POP), ','.join(POP_DELETED))).encode())
            c.close()
            return
        elif words[0] == 'DELETE':
            b = BOXES[words[1]]
            b.msgs = [m for m in b.msgs if m.uid != int(words[2])]
        CHANGED.notify_all()
    c.sendall(b'OK\n')
    c.close()


# ------------------------------------------------------------------ POP3

POP = []  # Nachrichten des POP3-Postfachs: (uidl, raw)
POP_DELETED = []  # per DELE gelöschte UIDLs (für Tests)


def pop_conn(c):
    f = c.makefile('rb')

    def send(line):
        c.sendall((line + '\r\n').encode())

    send('+OK fake POP3 ready')
    authed, user, marked = False, None, set()
    try:
        while True:
            line = f.readline()
            if not line:
                break
            parts = line.decode().strip().split(' ', 1)
            cmd, arg = parts[0].upper(), (parts[1] if len(parts) > 1 else '')
            with LOCK:
                msgs = list(POP)
            if cmd == 'CAPA':
                send('+OK'); send('USER'); send('UIDL'); send('.')
            elif cmd == 'USER':
                user = arg; send('+OK')
            elif cmd == 'PASS':
                if arg == 'secret':
                    authed = True; send('+OK logged in')
                else:
                    send('-ERR [AUTH] invalid password')
            elif not authed:
                send('-ERR not authenticated')
            elif cmd == 'STAT':
                send('+OK %d %d' % (len(msgs), sum(len(r) for _, r in msgs)))
            elif cmd in ('LIST', 'UIDL'):
                send('+OK')
                for i, (uidl, raw) in enumerate(msgs, 1):
                    if i in marked:
                        continue
                    send('%d %s' % (i, uidl if cmd == 'UIDL' else len(raw)))
                send('.')
            elif cmd == 'RETR':
                uidl, raw = msgs[int(arg) - 1]
                send('+OK %d octets' % len(raw))
                for l in raw.split(b'\r\n'):
                    c.sendall((b'.' + l if l.startswith(b'.') else l) + b'\r\n')
                send('.')
            elif cmd == 'DELE':
                marked.add(int(arg)); send('+OK deleted')
            elif cmd == 'NOOP':
                send('+OK')
            elif cmd == 'QUIT':
                with LOCK:
                    for i in sorted(marked, reverse=True):
                        uidl, _ = POP[i - 1]
                        POP_DELETED.append(uidl)
                        del POP[i - 1]
                send('+OK bye')
                break
            else:
                send('-ERR unknown')
    finally:
        c.close()


def start_smtp(port):
    from aiosmtpd.controller import Controller
    from aiosmtpd.smtp import AuthResult

    class Handler:
        async def handle_DATA(self, server, session, envelope):
            with LOCK:
                BOXES['INBOX'].add(envelope.original_content)
                CHANGED.notify_all()
            return '250 OK'

    async def auth_XOAUTH2(self, server, args):
        import base64
        if len(args) > 1:
            data = base64.b64decode(args[1]).decode()
        else:
            resp = await server.challenge_auth('')
            data = resp.decode(errors='replace') if isinstance(resp, bytes) else str(resp)
        return AuthResult(success='auth=Bearer good-token' in data, handled=False)

    Handler.auth_XOAUTH2 = auth_XOAUTH2

    def auth(server, session, envelope, mechanism, auth_data):
        return AuthResult(success=getattr(auth_data, 'password', b'') in (b'secret', 'secret'))

    ctl = Controller(Handler(), hostname='127.0.0.1', port=port,
                     authenticator=auth, auth_require_tls=False)
    ctl.start()
    return ctl


if __name__ == '__main__':
    imap_port, smtp_port, ctl_port = map(int, sys.argv[1:4])
    if len(sys.argv) > 4:
        pop_port = int(sys.argv[4])
        threading.Thread(target=serve, args=(pop_port, lambda c: threading.Thread(target=pop_conn, args=(c,), daemon=True).start()), daemon=True).start()
    start_smtp(smtp_port)
    threading.Thread(target=serve, args=(ctl_port, lambda c: threading.Thread(target=control, args=(c,), daemon=True).start()), daemon=True).start()
    print('ready', flush=True)
    serve(imap_port, lambda c: Conn(c).start())
