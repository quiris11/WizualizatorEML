// Testy odczytu wiadomości: nic z maila nie może zniknąć po cichu.
// Uruchomienie: node --test tests/test-odczytu.js   (bez dodatkowych pakietów; dane są zmyślone)
const fs = require('fs'), path = require('path'), vm = require('vm');
const test = require('node:test'), assert = require('node:assert');

/* ── Załadowanie skryptu z EML-Gmail.html z atrapą strony ── */
const page = fs.readFileSync(path.join(__dirname, '..', 'EML-Gmail.html'), 'utf8');
const script = page.slice(page.lastIndexOf('<script>') + 8, page.lastIndexOf('</script>'));
const element = () => ({ style: {}, classList: { add() {}, remove() {} }, addEventListener() {} });
const app = {
    document: { getElementById: element, body: element() },
    window: { addEventListener() {}, location: { hash: '' } },
    DOMPurify: { sanitize: x => x },
    TextDecoder, TextEncoder, atob, btoa, URLSearchParams, console, setTimeout, clearTimeout, navigator: { platform: "" }
};
vm.createContext(app);
vm.runInContext(script, app);

const eml   = src => app.parseMessageBytes(new Uint8Array(Buffer.isBuffer(src) ? src : Buffer.from(src)));
const names = r => Array.from(r.attachments, a => a.name);
const data  = a => Buffer.from(a.bytes).toString('latin1');
const HEAD  = 'From: Jan <jan@example.pl>\r\nTo: ola@example.pl\r\nSubject: Test\r\nMIME-Version: 1.0\r\n';
const multi = (parts, b = 'XX', type = 'mixed') =>
    HEAD + `Content-Type: multipart/${type}; boundary="${b}"\r\n\r\n` + parts.map(p => `--${b}\r\n${p}\r\n`).join('') + `--${b}--\r\n`;
const TXT = 'Content-Type: text/plain; charset=utf-8\r\n\r\nTRESC';
const HTML = 'Content-Type: text/html\r\n\r\n<p>HTML</p>';
const B64 = 'Content-Transfer-Encoding: base64\r\n';

test('zwykły mail z załącznikiem', () => {
    const r = eml(multi([TXT, `Content-Type: application/pdf; name="a.pdf"\r\n${B64}Content-Disposition: attachment; filename="a.pdf"\r\n\r\nQUJD`]));
    assert.equal(r.body, 'TRESC'); assert.deepEqual(names(r), ['a.pdf']); assert.equal(data(r.attachments[0]), 'ABC');
    assert.equal(r.warnings.length, 0); assert.equal(r.email, 'jan@example.pl');
});
test('nazwa załącznika zapisana w kawałkach (RFC 2231)', () => {
    const r = eml(multi([TXT, `Content-Type: application/pdf\r\n${B64}Content-Disposition: attachment;\r\n filename*0*=UTF-8''Za%C5;\r\n filename*1*=%82%C4%85cznik;\r\n filename*2=".pdf"\r\n\r\nQUJD`]));
    assert.deepEqual(names(r), ['Załącznik.pdf']);
});
test('załączniki bez nazwy trafiają na listę', () => {
    const r = eml(multi([TXT, `Content-Type: application/pdf\r\n${B64}Content-Disposition: attachment\r\n\r\nQUJD`,
        'Content-Type: message/rfc822\r\n\r\nFrom: x@example.pl\r\nSubject: Przekazana\r\n\r\nWEWN']));
    assert.deepEqual(names(r), ['zalacznik-1.pdf', 'Przekazana.eml']);
    assert.equal(eml(Buffer.from(r.attachments[1].bytes)).body, 'WEWN');
});
test('zaproszenie z kalendarza', () => {
    const r = eml(multi([TXT, HTML, 'Content-Type: text/calendar; method=REQUEST\r\n\r\nBEGIN:VCALENDAR'], 'XX', 'alternative'));
    assert.deepEqual(names(r), ['zalacznik-1.ics']); assert.equal(r.body, 'TRESC'); assert.match(r.htmlBody, /HTML/);
});
test('załącznik .txt nie wkleja się w treść', () => {
    const r = eml(multi([HTML, 'Content-Type: text/plain; name="log.txt"\r\nContent-Disposition: attachment; filename="log.txt"\r\n\r\nLOG']));
    assert.deepEqual(names(r), ['log.txt']); assert.equal(r.body, 'HTML'); assert.equal(data(r.attachments[0]), 'LOG');
});
test('treść z nazwą pliku widać w treści i na liście', () => {
    const r = eml(multi(['Content-Type: text/plain; name="mail.txt"\r\n\r\nTRESC']));
    assert.equal(r.body, 'TRESC'); assert.deepEqual(names(r), ['mail.txt']);
});
test('typ części wielkimi literami i część bez nagłówków', () => {
    assert.equal(eml(multi(['Content-Type: TEXT/PLAIN\r\n\r\nTRESC'])).body, 'TRESC');
    assert.equal(eml(multi(['\r\nAkapit 1\r\n\r\nAkapit 2'])).body, 'Akapit 1\n\nAkapit 2');
});
test('kilka części treści: widać wszystkie, po kolei', () => {
    const alt = (b, t) => `Content-Type: multipart/alternative; boundary="${b}"\r\n\r\n--${b}\r\nContent-Type: text/html\r\n\r\n<p>${t}</p>\r\n--${b}--`;
    const r = eml(multi([alt('n1', 'PIERWSZA'), alt('n2', 'DRUGA'), 'Content-Type: text/plain\r\n\r\nSTOPKA']));
    assert.match(r.htmlBody, /PIERWSZA[\s\S]*DRUGA[\s\S]*STOPKA/); assert.match(r.body, /PIERWSZA[\s\S]*DRUGA[\s\S]*STOPKA/);
});
test('zdjęcie z iPhone’a między tekstem', () => {
    const img = `Content-Type: image/png; name="z.png"\r\nContent-Disposition: inline; filename="z.png"\r\n${B64}\r\nQUJD`;
    const r = eml(multi([TXT, img, 'Content-Type: text/plain\r\n\r\nPODPIS']));
    assert.match(r.htmlBody, /TRESC[\s\S]*data:image\/png;base64,QUJD[\s\S]*PODPIS/); assert.deepEqual(names(r), ['z.png']);
});
test('obrazek cid: podmieniony, brakujący zgłoszony', () => {
    const r = eml(multi(['Content-Type: text/html\r\n\r\n<img src="cid:a@x"><img src=cid:brak>', `Content-Type: image/png\r\nContent-ID: <a@x>\r\n${B64}\r\nQUJD`], 'XX', 'related'));
    assert.equal(r.htmlBody.match(/QUJD/g).length, 1); assert.equal(names(r).length, 0); assert.match(r.warnings.join(), /nie ma w pliku/);
});
test('granice: podobne do siebie, ze spacją i z apostrofem', () => {
    const inner = 'Content-Type: multipart/alternative; boundary="XX1"\r\n\r\n--XX1\r\nContent-Type: text/plain\r\n\r\nTRESC\r\n--XX1--';
    const r = eml(multi([inner, `Content-Type: application/pdf; name="a.pdf"\r\n${B64}\r\nQUJD`]));
    assert.equal(r.body, 'TRESC'); assert.deepEqual(names(r), ['a.pdf']);
    for (const b of ['gra nica', "gra'nica", 'a+b(c)=?/d-e']) { const x = eml(multi([TXT, HTML], b)); assert.match(x.htmlBody, /TRESC[\s\S]*HTML/); }
});
test('polskie znaki w starych kodowaniach', () => {
    const l2 = Buffer.from([0xbf, 0xf3, 0xb3, 0xe6]);
    for (const cs of ['charset=iso-8859-2', 'charset=windows-1250', 'charset=us-ascii', 'charset=utf-8'])
        assert.equal(eml(Buffer.concat([Buffer.from(HEAD + `Content-Type: text/plain; ${cs}\r\nContent-Transfer-Encoding: 8bit\r\n\r\n`), l2])).body, 'żółć', cs);
    assert.equal(eml(HEAD + 'Content-Type: text/plain; charset=utf-8\r\n\r\nżółć').body, 'żółć');
});
test('temat i nadawca: litera rozcięta, surowe znaki', () => {
    assert.equal(app.decodeHeader('=?UTF-8?Q?za=C5?= =?UTF-8?Q?=82_b?= c'), 'zał b c');
    assert.equal(eml('From: skaner@localhost\r\nSubject: żółć\r\n\r\nt').subject, 'żółć');
    assert.equal(eml('From: skaner@localhost\r\nSubject: x\r\n\r\nt').email, 'skaner@localhost');
    assert.match(eml('Subject: x\r\n\r\nTRESC').warnings.join(), /adresu nadawcy/);
});
test('załącznik tekstowy pobiera się bajt w bajt', () => {
    const r = eml(multi(['Content-Type: text/csv; charset=windows-1250; name="d.csv"\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n=B9=E6;1=\r\n2']));
    assert.equal(data(r.attachments[0]), '\xb9\xe6;12');
});
test('cała wiadomość to jeden plik', () => {
    const r = eml(HEAD + `Content-Type: application/pdf; name="skan.pdf"\r\n${B64}\r\nQUJD`);
    assert.deepEqual(names(r), ['skan.pdf']); assert.match(r.warnings.join(), /sprawdź załączniki/);
});
test('uszkodzone: ucięta, dopisek po końcu, brak granicy', () => {
    assert.match(eml(multi([TXT]).replace('--XX--\r\n', '')).warnings.join(), /ucięt/);
    assert.deepEqual(names(eml(multi([TXT]) + '\r\nDOPISEK')), ['tekst-po-wiadomosci.txt']);
    assert.match(eml(HEAD + 'Content-Type: multipart/mixed; boundary=zla\r\n\r\nTRESC').body, /TRESC/);
    assert.match(eml(HEAD + `Content-Type: text/plain\r\n${B64}\r\n${btoa('TRESC')}\r\n___ stopka listy`).body, /TRESC\n___ stopka/);
});
test('cytowanie zachowuje adres nadawcy', () =>
    assert.match(eml(HEAD + 'Content-Type: text/html\r\n\r\n<p>x</p>').replyBodyHtml, /Jan &lt;jan@example\.pl&gt;/));

/* ── MSG: minimalny zapis kontenera OLE2 ── */
function cfb(tree) {
    const S = 512, NIL = 0xFFFFFFFF, END = 0xFFFFFFFE, secs = [], fat = [];
    const dir = [{ n: 'Root Entry', t: 5, s: END, z: 0, r: NIL, c: NIL }];
    const add = b => {
        if (!b.length) return END;
        const n = Math.ceil(b.length / S), first = secs.length;
        for (let i = 0; i < n; i++) { const x = Buffer.alloc(S); b.copy(x, 0, i * S, (i + 1) * S); secs.push(x); fat.push(i === n - 1 ? END : first + i + 1); }
        return first;
    };
    const level = (parent, obj) => {
        let prev = -1;
        for (const [k, v] of Object.entries(obj)) {
            const i = dir.length, leaf = Buffer.isBuffer(v);
            dir.push({ n: k, t: leaf ? 2 : 1, s: leaf ? add(v) : 0, z: leaf ? v.length : 0, r: NIL, c: NIL });
            if (prev < 0) dir[parent].c = i; else dir[prev].r = i;
            prev = i;
            if (!leaf) level(i, v);
        }
    };
    level(0, tree);
    const d = Buffer.alloc(dir.length * 128);
    dir.forEach((e, i) => {
        const o = i * 128;
        d.write(e.n, o, 'utf16le'); d.writeUInt16LE(e.n.length * 2 + 2, o + 64); d[o + 66] = e.t;
        [[68, NIL], [72, e.r], [76, e.c], [116, e.s], [120, e.z]].forEach(([p, v]) => d.writeUInt32LE(v, o + p));
    });
    const dirStart = add(d), fatStart = secs.length;
    let nf = 1; while (secs.length + nf > nf * 128) nf++;
    for (let i = 0; i < nf; i++) fat.push(0xFFFFFFFD);
    while (fat.length < nf * 128) fat.push(NIL);
    const fb = Buffer.alloc(nf * S); fat.forEach((v, i) => fb.writeUInt32LE(v, i * 4));
    const h = Buffer.alloc(S); Buffer.from('d0cf11e0a1b11ae1', 'hex').copy(h);
    h.writeUInt16LE(9, 0x1e); h.writeUInt16LE(6, 0x20);
    [[0x2c, nf], [0x30, dirStart], [0x38, 0], [0x3c, END], [0x44, END]].forEach(([p, v]) => h.writeUInt32LE(v, p));
    for (let i = 0; i < 109; i++) h.writeUInt32LE(i < nf ? fatStart + i : NIL, 0x4c + i * 4);
    return Buffer.concat([h, ...secs, fb]);
}
const u = s => Buffer.from(s, 'utf16le'), K = (id, t = '001F') => '__substg1.0_' + id + t;
const ATT = i => '__attach_version1.0_#' + i.toString(16).padStart(8, '0'), REC = '__recip_version1.0_#00000000';
const PROPS = '__properties_version1.0';
const props = (header, ...list) => {
    const b = Buffer.alloc(header + 16 * list.length);
    list.forEach(([id, t, v], i) => {
        const o = header + i * 16; b.writeUInt16LE(t, o); b.writeUInt16LE(id, o + 2);
        if (typeof v === 'bigint') b.writeBigUInt64LE(v, o + 8); else b.writeInt32LE(v, o + 8);
    });
    return b;
};
const time = s => (BigInt(Date.parse(s)) + 11644473600000n) * 10000n;
const recipient = n => ({ [PROPS]: props(8, [0x0C15, 3, 1]), [K('3001')]: u(n) });
const msg = tree => eml(cfb({ [K('0037')]: u('Temat'), [K('0C1A')]: u('Jan'), [K('0C1F')]: u('jan@example.pl'), ...tree }));
const mela = s => { const b = Buffer.alloc(16); b.writeUInt32LE(s.length + 12, 0); b.writeUInt32LE(s.length, 4); b.write('MELA', 8); return Buffer.concat([b, Buffer.from(s, 'latin1')]); };

test('MSG: dołączona wiadomość i jej adresaci', () => {
    const inner = { [PROPS]: props(24), [K('0037')]: u('Wewn'), [K('1000')]: u('WEWN'), [REC]: recipient('Obcy'), [ATT(0)]: { [K('3707')]: u('w.pdf'), [K('3701', '0102')]: Buffer.from('ABC') } };
    const r = msg({ [K('1000')]: u('TRESC'), [REC]: recipient('Ola'), [ATT(0)]: { [K('3001')]: u('Przekazana'), [K('3701', '000D')]: inner } });
    assert.equal(r.to, 'Ola'); assert.deepEqual(names(r), ['Przekazana']);
    const m = r.attachments[0].message;
    assert.equal(m.body, 'WEWN'); assert.equal(m.to, 'Obcy'); assert.deepEqual(names(m), ['w.pdf']);
});
test('MSG: kodowanie i obrazek w treści', () => {
    const z = Buffer.from([0xbf, 0xf3, 0xb3, 0xe6]);
    const r = msg({ [PROPS]: props(32, [0x3FDE, 3, 28592]), [K('1013', '0102')]: Buffer.concat([z, Buffer.from('<img src="cid:i1">')]), [ATT(0)]: { [K('3707')]: u('i.png'), [K('3712')]: u('i1'), [K('3701', '0102')]: Buffer.from('ABC') } });
    assert.match(r.htmlBody, /^żółć<img src="data:image\/png;base64,QUJD">/);
    assert.equal(msg({ [PROPS]: props(32, [0x3FFD, 3, 1250]), [K('1000', '001E')]: z }).body, 'żółć');
});
test('MSG: treść tylko w RTF', () => {
    const html = msg({ [K('1009', '0102')]: mela("{\\rtf1\\ansi\\ansicpg1250\\fromhtml1 \\deff0{\\fonttbl{\\f0\\fcharset238 Arial;}}{\\*\\htmltag64 <p>}\\htmlrtf \\par\\htmlrtf0 \\'bf\\u243?\\'b3\\'e6 {\\*\\htmltag84 <b>}X{\\*\\htmltag92 </b>}{\\*\\htmltag72 </p>}}") });
    assert.equal(html.htmlBody, '<p>żółć <b>X</b></p>');
    const text = msg({ [K('1009', '0102')]: mela("{\\rtf1\\ansi\\ansicpg1250{\\fonttbl{\\f0 Arial;}}\\f0 Raz\\par Dwa \\'b9}") });
    assert.equal(text.body, 'Raz\nDwa ą'); assert.deepEqual(names(text), ['tresc.rtf']);
});
test('MSG: kompresja RTF (przykład z dokumentacji MS-OXRTFCP)', () => {
    const hex = '2d0000002b0000004c5a4675f1c5c7a703000a007263706731323542320af32068656c090020627705b06c647d0a800fa0';
    assert.equal(app.decompressRtf(new Uint8Array(Buffer.from(hex, 'hex'))), '{\\rtf1\\ansi\\ansicpg1252\\pard hello world}\r\n');
});
test('MSG: załącznik pusty i jako odnośnik', () => {
    const r = msg({ [ATT(0)]: { [K('3707')]: u('pusty.txt'), [K('3701', '0102')]: Buffer.alloc(0) }, [ATT(1)]: { [PROPS]: props(8, [0x3705, 3, 7]), [K('3707')]: u('chmura.docx') } });
    assert.deepEqual(names(r), ['pusty.txt', 'chmura.docx']); assert.equal(r.attachments[1].bytes, null); assert.match(r.warnings.join(), /tylko odnośnik/);
});
test('MSG: data wysłania, a nie utworzenia', () =>
    assert.match(msg({ [PROPS]: props(32, [0x3007, 0x40, time('2026-12-01T10:00:00Z')], [0x0039, 0x40, time('2020-01-05T10:00:00Z')]) }).date, /05 Jan 2020/));
test('MSG: 200 załączników', () => {
    const many = {}; for (let i = 0; i < 200; i++) many[ATT(i)] = { [K('3707')]: u('z' + i), [K('3701', '0102')]: Buffer.from('A') };
    assert.equal(msg(many).attachments.length, 200);
});

/* ── Funkcje podglądu ── */
test('adresy stron w tekście: bez kropki i nawiasu na końcu', () => {
    const links = t => Array.from(app.splitLinks(t)).filter(p => p.href).map(p => p.href);
    assert.deepEqual(links('Zobacz https://example.pl/a, (www.example.pl) i https://example.pl/x_(y).'),
        ['https://example.pl/a', 'https://www.example.pl', 'https://example.pl/x_(y)']);
    const text = 'a https://example.pl. b';
    assert.equal(Array.from(app.splitLinks(text)).map(p => p.text).join(''), text);
});
test('nazwy odbiorców, także z przecinkiem w cudzysłowie i po średniku', () => {
    assert.deepEqual(Array.from(app.recipientNames('Jan <jan@example.pl>, "Nowak, Ola" <ola@example.pl>; <x@example.pl>, y@example.pl')),
        ['Jan', 'Nowak, Ola', 'x@example.pl', 'y@example.pl']);
});
test('odmiana liczby załączników', () => {
    assert.deepEqual([1, 3, 5, 12, 22].map(app.countLabel),
        ['1 załącznik', '3 załączniki', '5 załączników', '12 załączników', '22 załączniki']);
});
test('plik .zip ze wszystkimi załącznikami', () => {
    const zip = Buffer.from(app.buildZip([{ name: 'żółw.txt', bytes: new Uint8Array(Buffer.from('ABC')) }, { name: 'żółw.txt', bytes: new Uint8Array(Buffer.from('DEF')) }]));
    assert.equal(zip.readUInt32LE(0), 0x04034b50); assert.equal(zip.readUInt32LE(14), 0xA3830348);   // CRC-32 z „ABC”
    assert.equal(zip.readUInt16LE(zip.length - 12), 2);
    assert.ok(zip.includes(Buffer.from('żółw (2).txt')));
});
