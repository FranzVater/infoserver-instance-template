# infoserver-instance-template

Template for a new [Infoserver](https://github.com/FranzVater/infoserver-base) instance: the pages,
skin and configuration a portal owns itself, example pages, and a script that sets up the instance
directory and its database in one step. Licensed under Apache 2.0.

An Infoserver portal consists of [infoserver-base](https://github.com/FranzVater/infoserver-base)
(code, administration pages, manuals), [infoserver-node](https://github.com/FranzVater/infoserver-node)
(the HTTP server) and an **instance directory** with the content and configuration of one portal.
This repo is the starting point for that instance directory.

**Language:** the pages of this template and the user interface of Infoserver are in German
(`works/content/de/`). English and Spanish versions (`works/content/en/`, `works/content/es/`) are
planned; they need the remaining German texts in the code of infoserver-base moved to the text
table (`is_texts`) first.

## Quick start

```sh
git clone https://github.com/FranzVater/infoserver-base.git
git clone https://github.com/FranzVater/infoserver-node.git
git clone https://github.com/FranzVater/infoserver-instance-template.git
cd infoserver-node && npm install && cd ..

cd infoserver-instance-template
./new_instance.sh --dir /home/portal/my-portal --title "My Portal" --domain portal.example.org \
                  --admin admin --first Ada --last Admin --email admin@example.org
```

The editor TinyMCE (minutes, communication logs, cases, discussions) comes with `npm install` in
infoserver-node; the script links it into the instance.

Missing options are asked for. The script needs `psql`, `openssl`, `python3`, Node.js and sudo
rights for the `postgres` user (it creates the database user and the database). It prints the
remaining manual steps at the end: imprint and privacy pages, mail server, systemd service and Apache.

## What `new_instance.sh` does

1. Copies `works/content/` (pages, skin) and `siteadmin/config/docs.xml` into the new directory and
   fills in the portal name and domain.
2. Links the shared docs of infoserver-base into the instance: administration pages (`portal.admin.*`),
   manuals, icons, and the JavaScript libraries, images and fonts under `works/public/`.
3. Writes `siteadmin/config/instance` (with a new random `PWSalt`) and `siteadmin/config/server.ini`.
4. Creates the database user (with a random password, unless it exists) and the database; loads
   `base.sql` and `seed.sql` of infoserver-base and `schema/instance.sql` of this repo; runs
   `migrate.sh` and creates the first admin account (`create_admin.sh` asks for the password).
5. Creates the examples with `tools/create_examples.js` (skip with `--no-examples`).

`server.ini`, `instance` and `server_secret` (created by the server on its first start) contain
secrets; the prepared `.gitignore` of the instance keeps them out of version control.

## Contents

| Path | Purpose |
|---|---|
| `works/content/de/site` | Public pages: start, login, contact, imprint, privacy (placeholders), error pages |
| `works/content/de/skin.site` | Default skin: page templates, CSS, [Lucide](https://lucide.dev) icons, neutral logo and colours (`corporate.css`) |
| `works/content/de/skin.multishow` | Skin for slide shows |
| `works/content/de/portal.*`, `site.*`, `template.*` | Pages the code expects: discussions, minutes, cases, to-dos, mail and PDF templates, templates for group and user pages |
| `works/content/de/portal.admin.index` | Start page of the administration (a copy, so the instance can add its own tiles) |
| `works/content/de/beispiel.*` | Examples: overview, info page, book |
| `siteadmin/config/docs.xml` | Mapping of URL patterns to page templates and skins |
| `schema/instance.sql` | `is_docs` entries of these pages and the example group |
| `tools/create_examples.js` | Example group page, discussion, minutes and communication log |
| `instance.gitignore`, `modules.json.example` | Become `.gitignore` and `modules.json` of the instance |

## Examples

Visible to logged-in users only, listed on the page *Beispiele* (`beispiel.index`):

- an info page and a small book with two chapters,
- the group *Beispielgruppe* (ID 2005001) with its group page; the admin is a member,
- a discussion with two posts, minutes with an action item and an appointment, and a
  communication log entry for the group.

Delete them in the administration once they are no longer needed.

## Customising

- Colours and fonts: `skin.site/skin/corporate.css` and `skin.site/fonts/`.
- Logo and favicons: `skin.site/skin/logo.png`, `logo.svg`, `favicon.png`, `favicon.ico`,
  `apple-touch-icon.png`.
- Pages and skins are copies owned by the instance; updates of this template do not reach existing
  instances. Docs linked to infoserver-base (administration pages, manuals) follow base updates.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
Copyright 2010 Franz Vater <FranzVater@videt.de>
