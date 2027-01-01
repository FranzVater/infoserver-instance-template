/**
 * Legt die Beispieldaten einer neuen Instanz an: Mitgliedschaft des Admins in der
 * Beispielgruppe (2005001), deren Gruppenseite, eine Diskussion, ein Protokoll und
 * ein Comlog. Benutzt dieselben Funktionen wie die Weboberfläche (lib/ajax/*), damit
 * die Daten genau so aussehen, als wären sie im Portal angelegt worden.
 *
 * Schon vorhandene Beispiele bleiben unverändert; das Skript darf mehrfach laufen.
 *
 * Aufruf aus infoserver-node (wie die Werkzeuge in infoserver-base/tools):
 *   INSTANCE_DIR=/home/portal/<instanz> node --preserve-symlinks \
 *      ../infoserver-instance-template/tools/create_examples.js <admin-login>
 */
import path                     from 'node:path';
import { existsSync, mkdirSync, copyFileSync } from 'node:fs';
import { randomUUID }           from 'node:crypto';
import { pathToFileURL }        from 'node:url';

// lib/ über den Symlink im Arbeitsverzeichnis (infoserver-node/lib) laden, damit 'pg'
// aus infoserver-node/node_modules gefunden wird.
const lib = f => import(pathToFileURL(path.join(process.cwd(), 'lib', f)).href);
const { config }           = await lib('config.js');
const { query, queryOne }  = await lib('db.js');
const threads              = await lib('ajax/threads.js');
const minutes              = await lib('ajax/minutes.js');
const comlogs              = await lib('ajax/comlogs.js');

const GROUP    = 2005001;
const THREAD   = '3f6c2a9e-8d41-4b7a-9c15-2e7d4a1b0c01';
const MINUTES  = '5a9d1e3b-6c27-4f80-8b42-91c3e5d7a002';
const COMLOG   = '8c4e2b7a-1d93-4e6f-a058-73b1c9d2e003';
const LANGS    = ['de', 'en'];

const login = process.argv[2];
if (!login) { console.error('Aufruf: create_examples.js <admin-login>'); process.exit(1); }

const user = await queryOne('SELECT pid FROM is_users WHERE login = $1', [login]);
if (!user) { console.error(`Benutzer ${login} nicht gefunden`); process.exit(1); }
const pid = String(user.pid);

const group = await queryOne('SELECT ugid FROM is_usergroups WHERE ugid = $1', [GROUP]);
if (!group) { console.error(`Beispielgruppe ${GROUP} fehlt (schema/instance.sql einspielen)`); process.exit(1); }

const session = { userid: pid, login, groups: ['1', '2', '3', String(GROUP), '2005000', pid], privileges: [] };
const GLOBAL_WRITE = 14;
const fail = (what, r) => { if (r?.Result !== 'OK') throw new Error(`${what}: ${JSON.stringify(r)}`); };
const log  = msg => console.log(`  ${msg}`);

// 1. Admin in die Beispielgruppe
if (!await queryOne('SELECT 1 FROM is_ugmembers WHERE ugid = $1 AND userid = $2', [GROUP, pid])) {
   await query('INSERT INTO is_ugmembers (ugid, userid) VALUES ($1, $2)', [GROUP, pid]);
   log(`${login} ist Mitglied der Beispielgruppe`);
}

// 2. Gruppenseite je Sprache aus template.group (wie processors/UserGroupPage.js)
for (const LANG of LANGS) {
   if (!existsSync(path.join(config.workbase, LANG, 'template.group', '_wiki.html'))) continue;
   const docname = `group.${GROUP}`;
   const docpath = `works/${LANG}/${docname}`;
   const docdir  = path.join(config.workbase, LANG, docname);
   const wikif   = path.join(docdir, '_wiki.html');
   mkdirSync(path.join(docdir, 'files'), { recursive: true });
   if (!existsSync(wikif)) copyFileSync(path.join(config.workbase, LANG, 'template.group', '_wiki.html'), wikif);
   if (!await queryOne('SELECT 1 FROM is_docs WHERE path = $1', [docpath])) {
      const tmpl = await queryOne(
         `SELECT pagetemplate, skin FROM is_docs WHERE path = $1 AND istemplate = true`, [`works/${LANG}/template.group`]);
      await query(
         `INSERT INTO is_docs (path, title, doctype, uuid, audience, contribute, publisher, upload, owner, pagetemplate, skin)
          VALUES ($1, 'Beispielgruppe', 'group', $2, 2, $3, $3, $3, $4, $5, $6)`,
         [docpath, randomUUID(), GROUP, config.ownerAccount ? String(config.ownerAccount) : '2005000',
          tmpl?.pagetemplate ?? 'pt_desktop_1', tmpl?.skin ?? 'skin.site']);
      log(`Gruppenseite angelegt (${LANG})`);
   }
}

// Lesen dürfen alle angemeldeten Benutzer (Gruppe 2), damit die Links der Beispielseite
// für jeden funktionieren; ändern nur die Beispielgruppe.
const REGISTERED = '2';
const groupRoles = { audience: REGISTERED, contribute: String(GROUP), publisher: String(GROUP) };

// 3. Diskussion mit zwei Beiträgen
if (!await queryOne('SELECT 1 FROM is_threads WHERE threadid = $1', [THREAD])) {
   fail('Diskussion', await threads.putThread(THREAD,
      { title: 'Beispiel: Wie organisieren wir das Sommerfest?', ...groupRoles }, session, GLOBAL_WRITE));
   fail('Beitrag', await threads.putPost(randomUUID(), { threadid: THREAD, headline: 'Termin und Ort',
      text: 'Vorschlag: Samstag, 14 Uhr im Hof. Wer kümmert sich um Getränke?' }, session));
   fail('Beitrag', await threads.putPost(randomUUID(), { threadid: THREAD, headline: 'Getränke',
      text: 'Ich übernehme die Getränke. Bitte bis Freitag Bescheid geben, wie viele kommen.' }, session));
   log('Diskussion angelegt');
}

// 4. Protokoll mit Aufgabe und Termin
if (!await queryOne('SELECT 1 FROM is_minutes WHERE id = $1', [MINUTES])) {
   const due  = new Date(Date.now() + 14 * 864e5).toISOString().slice(0, 10);
   const appt = new Date(Date.now() + 28 * 864e5).toISOString().slice(0, 10) + 'T18:00';
   fail('Protokoll', await minutes.put(MINUTES, {
      title: 'Beispiel: Gruppentreffen', date: new Date().toISOString().slice(0, 10), kind: 'sitzung',
      intro: '<p>Anwesend: alle Mitglieder der Beispielgruppe.</p>', ...groupRoles,
      chunks: [
         { id: randomUUID(), title: 'Begrüßung', text: '<p>Die Tagesordnung wird angenommen.</p>' },
         { id: randomUUID(), title: 'Sommerfest',
           text: '<p>Das Sommerfest findet im Hof statt; Details in der Diskussion.</p>',
           todos: [{ uuid: randomUUID(), task: 'Getränke für das Sommerfest besorgen', due, owner: pid }],
           appointments: [{ uuid: randomUUID(), title: 'Nächstes Gruppentreffen', datetime: appt }] },
      ],
   }, session, GLOBAL_WRITE));
   log('Protokoll angelegt');
}

// 5. Comlog zur Beispielgruppe
if (!await queryOne('SELECT 1 FROM is_comlogs WHERE id = $1', [COMLOG])) {
   fail('Comlog', await comlogs.put(COMLOG, {
      subjectType: 'usergroup', subjectId: String(GROUP), ...groupRoles,
      chunks: [{ id: randomUUID(), title: 'Gruppe gegründet', contactType: 'notiz',
                 text: '<p>Die Beispielgruppe wurde bei der Einrichtung des Portals angelegt.</p>' }],
   }, session, GLOBAL_WRITE));
   log('Comlog angelegt');
}

console.log('Beispieldaten vollständig.');
process.exit(0);
