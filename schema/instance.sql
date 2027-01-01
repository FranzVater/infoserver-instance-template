-- infoserver-instance-template: Einträge der Instanz-Docs und der Beispiele
--
-- Ergänzt schema/seed.sql von infoserver-base, das nur die Docs von infoserver-base einträgt.
-- Wird von new_instance.sh nach base.sql und seed.sql eingespielt; jeder Eintrag nur,
-- wenn er fehlt (darf mehrfach laufen).
--
-- Gruppen: 2 = alle angemeldeten Benutzer, 2005000 = Portal-Admins,
--          2005001 = Beispielgruppe (unten angelegt).

SET search_path TO infoserver;

-- Hilfsfunktion: is_docs-Eintrag anlegen, wenn er fehlt
CREATE OR REPLACE FUNCTION pg_temp.add_doc(p_path text, p_title text, p_doctype text,
      p_audience bigint, p_contribute bigint, p_upload bigint, p_publisher bigint, p_owner bigint,
      p_istemplate boolean, p_pagetemplate text, p_skin text) RETURNS void AS $$
   INSERT INTO infoserver.is_docs (path, title, doctype, audience, contribute, upload, publisher, owner,
                                   istemplate, uuid, pagetemplate, skin)
   SELECT p_path, p_title, p_doctype, p_audience, p_contribute, p_upload, p_publisher, p_owner,
          p_istemplate, gen_random_uuid()::text, p_pagetemplate, p_skin
   WHERE NOT EXISTS (SELECT 1 FROM infoserver.is_docs WHERE path = p_path);
$$ LANGUAGE sql;

-- Öffentliche Seiten und Skin der Instanz
SELECT pg_temp.add_doc('public/de/site',      'Portal',                    'info', 1, NULL, 2005000, 2005000, 2005000, NULL, NULL,        'skin.site');
SELECT pg_temp.add_doc('works/de/site',       'Seiten des Portals',        'info', 3, NULL, NULL, 2005000, 2005000, false, 'pt_wiki_1', 'skin.site');
SELECT pg_temp.add_doc('public/de/skin.site', 'Skin Standard',             'skin', 1, 2005000, 2005000, 2005000, 2005000, NULL, NULL,     NULL);
SELECT pg_temp.add_doc('works/de/skin.site',  'Skin Standard',             'skin', 1, NULL, NULL, 2005000, 2005000, NULL, NULL,           'skin.site');

-- Seiten, die der Code erwartet
SELECT pg_temp.add_doc('works/de/portal.issues',      'Vorgänge',             'info',    2, NULL, NULL, 2005000, 2005000, NULL, 'pt_issues',   'skin.site');
SELECT pg_temp.add_doc('works/de/portal.minutes',     'Protokolle',           'minutes', 2, NULL, NULL, 2005000, 2005000, NULL, 'pt_minutes',  'skin.site');
SELECT pg_temp.add_doc('works/de/portal.threads',     'Diskussionen',         'info',    2, NULL, NULL, 2005000, 2005000, NULL, 'pt_threads',  'skin.site');
SELECT pg_temp.add_doc('works/de/portal.todos',       'Meine Aufgaben',       'info',    2, NULL, NULL, 2005000, 2005000, NULL, 'pt_wiki_1', 'skin.site');
SELECT pg_temp.add_doc('works/de/portal.todos.edit',  'Aufgabe bearbeiten',   'info',    2, NULL, NULL, 2005000, 2005000, NULL, 'pt_wiki_1',   'skin.site');
SELECT pg_temp.add_doc('works/de/site.mailtemplates', 'Mail-Vorlagen',        'info',    2005000, 2005000, 2005000, 2005000, 2005000, NULL, NULL, NULL);
SELECT pg_temp.add_doc('works/de/site.pdftemplates',  'PDF-Vorlagen',         'info',    2005000, 2005000, 2005000, 2005000, 2005000, NULL, NULL, NULL);

-- Vorlagen für neue Seiten (UserGroupPage, UserPage, neue Infoseiten)
SELECT pg_temp.add_doc('works/de/template.group',     'Gruppenseite - Vorlage',  'group', 2005000, 2005000, 2005000, 2005000, 2005000, true, 'pt_desktop_1', 'skin.site');
SELECT pg_temp.add_doc('works/de/template.userpage',  'Benutzerseite - Vorlage', 'user',  2005000, 2005000, 2005000, 2005000, 2005000, true, 'pt_desktop_1', 'skin.site');
SELECT pg_temp.add_doc('works/de/template.info',      'Info-Seite - Vorlage',    'info',  2005000, 2005000, 2005000, 2005000, 2005000, true, 'pt_wiki_1',    'skin.site');

-- Beispiele (nur für angemeldete Benutzer)
SELECT pg_temp.add_doc('works/de/beispiel.index',     'Beispiele',            'info', 2, 2005000, NULL, 2005000, 2005000, NULL, 'pt_wiki_1', 'skin.site');
SELECT pg_temp.add_doc('works/de/beispiel.infoseite', 'Beispiel: Infoseite',  'info', 2, 2005000, 2005000, 2005000, 2005000, NULL, 'pt_wiki_1', 'skin.site');
SELECT pg_temp.add_doc('works/de/beispiel.buch',      'Beispielbuch',         'info', 2, 2005000, NULL, 2005000, 2005000, NULL, 'pt_book_1', 'skin.site');

-- Englischer Zweig (works/content/en): dieselben Einträge wie für de, auch die Docs aus
-- seed.sql, mit gleichen Rechten. Titel ohne Übersetzung bleiben deutsch.
INSERT INTO is_docs (path, keywords, title, contribute, upload, owner, status, doctype, publisher, audience,
                     istemplate, uuid, observer, searchable, pagetemplate, skin, subdocs, tags)
SELECT replace(d.path, '/de/', '/en/'), d.keywords, COALESCE(t.title, d.title), d.contribute, d.upload, d.owner,
       d.status, d.doctype, d.publisher, d.audience, d.istemplate, gen_random_uuid()::text, d.observer,
       d.searchable, d.pagetemplate, d.skin, d.subdocs, d.tags
FROM is_docs d
LEFT JOIN (VALUES
   ('site',               'Portal pages'),
   ('skin.site',          'Default skin'),
   ('portal.issues',      'Cases'),
   ('portal.minutes',     'Minutes'),
   ('portal.threads',     'Discussions'),
   ('portal.todos',       'My tasks'),
   ('portal.todos.edit',  'Edit task'),
   ('site.mailtemplates', 'Mail templates'),
   ('site.pdftemplates',  'PDF templates'),
   ('template.group',     'Group page - template'),
   ('template.userpage',  'User page - template'),
   ('template.info',      'Info page - template'),
   ('beispiel.index',     'Examples'),
   ('beispiel.infoseite', 'Example: info page'),
   ('beispiel.buch',      'Sample book')
) AS t(doc, title) ON t.doc = split_part(d.path, '/', 3)
WHERE (d.path LIKE 'works/de/%' OR d.path LIKE 'public/de/%')
  AND NOT EXISTS (SELECT 1 FROM is_docs e WHERE e.path = replace(d.path, '/de/', '/en/'));

-- Beispielgruppe; Mitglieder, Gruppenseite, Diskussion, Protokoll und Comlog legt
-- tools/create_examples.js an
INSERT INTO is_usergroups (ugid, name, descr, nickname, uuid)
SELECT 2005001, 'beispielgruppe', 'Beispielgruppe', 'Beispielgruppe', gen_random_uuid()::text
WHERE NOT EXISTS (SELECT 1 FROM is_usergroups WHERE ugid = 2005001);
SELECT setval('is_usergroups_ugid_seq', GREATEST((SELECT max(ugid) FROM is_usergroups), 2005001));

-- Englische Titel der Verwaltungsseiten (stehen dort als Überschrift)
UPDATE infoserver.is_docs SET title = 'Backup' WHERE path = 'works/en/portal.admin.backup';
UPDATE infoserver.is_docs SET title = 'Books' WHERE path = 'works/en/portal.admin.books';
UPDATE infoserver.is_docs SET title = 'Page properties' WHERE path = 'works/en/portal.page.properties';
UPDATE infoserver.is_docs SET title = 'Outgoing mail' WHERE path = 'works/en/portal.admin.mail';
UPDATE infoserver.is_docs SET title = 'Comlog' WHERE path = 'works/en/portal.admin.comlogs';
UPDATE infoserver.is_docs SET title = 'Configuration' WHERE path = 'works/en/portal.admin.config';
UPDATE infoserver.is_docs SET title = 'Countries' WHERE path = 'works/en/portal.admin.countries';
UPDATE infoserver.is_docs SET title = 'Dashboard' WHERE path = 'works/en/portal.admin.dashboard';
UPDATE infoserver.is_docs SET title = 'Docpaths' WHERE path = 'works/en/portal.admin.docpaths';
UPDATE infoserver.is_docs SET title = 'Doctypes' WHERE path = 'works/en/portal.admin.doctypes';
UPDATE infoserver.is_docs SET title = 'Portal administration' WHERE path = 'works/en/portal.admin.index';
UPDATE infoserver.is_docs SET title = 'Local copies of base pages' WHERE path = 'works/en/portal.admin.localcopies';
UPDATE infoserver.is_docs SET title = 'Mailing lists' WHERE path = 'works/en/portal.admin.mailings';
UPDATE infoserver.is_docs SET title = 'Edit mail templates' WHERE path = 'works/en/portal.admin.mailtemplates';
UPDATE infoserver.is_docs SET title = 'Mount Nextcloud shares' WHERE path = 'works/en/portal.admin.nc-shares';
UPDATE infoserver.is_docs SET title = 'Organisations' WHERE path = 'works/en/portal.admin.ou';
UPDATE infoserver.is_docs SET title = 'Edit organisation' WHERE path = 'works/en/portal.admin.ou.edit';
UPDATE infoserver.is_docs SET title = 'Manage documents' WHERE path = 'works/en/portal.admin.pages';
UPDATE infoserver.is_docs SET title = 'Manage pages' WHERE path = 'works/en/portal.admin.pagesadmin';
UPDATE infoserver.is_docs SET title = 'Edit page templates' WHERE path = 'works/en/portal.admin.pagetemplates';
UPDATE infoserver.is_docs SET title = 'Edit PDF templates' WHERE path = 'works/en/portal.admin.pdftemplates';
UPDATE infoserver.is_docs SET title = 'Interest groups' WHERE path = 'works/en/portal.admin.peergroups';
UPDATE infoserver.is_docs SET title = 'Persons' WHERE path = 'works/en/portal.admin.persons';
UPDATE infoserver.is_docs SET title = 'Edit person' WHERE path = 'works/en/portal.admin.persons.edit';
UPDATE infoserver.is_docs SET title = 'Person selection by tags – e-mail' WHERE path = 'works/en/portal.admin.persons.mailto';
UPDATE infoserver.is_docs SET title = 'Person selection by tags' WHERE path = 'works/en/portal.admin.persons.select';
UPDATE infoserver.is_docs SET title = 'Privileges' WHERE path = 'works/en/portal.admin.privileges';
UPDATE infoserver.is_docs SET title = 'Processor catalogue' WHERE path = 'works/en/portal.admin.procdocs';
UPDATE infoserver.is_docs SET title = 'Processor privileges' WHERE path = 'works/en/portal.admin.processors';
UPDATE infoserver.is_docs SET title = 'Sidekicks' WHERE path = 'works/en/portal.admin.sidekicks';
UPDATE infoserver.is_docs SET title = 'Symbols / selection lists' WHERE path = 'works/en/portal.admin.symbols';
UPDATE infoserver.is_docs SET title = 'Tag catalogue' WHERE path = 'works/en/portal.admin.tags';
UPDATE infoserver.is_docs SET title = 'Teasers' WHERE path = 'works/en/portal.admin.teasers';
UPDATE infoserver.is_docs SET title = 'Texts / translations' WHERE path = 'works/en/portal.admin.texts';
UPDATE infoserver.is_docs SET title = 'Working groups' WHERE path = 'works/en/portal.admin.usergroups';
UPDATE infoserver.is_docs SET title = 'Users' WHERE path = 'works/en/portal.admin.users';
UPDATE infoserver.is_docs SET title = 'Edit user' WHERE path = 'works/en/portal.admin.users.edit';
