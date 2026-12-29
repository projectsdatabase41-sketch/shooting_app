"""Builds the single install SQL for an athlete's personal database: lib/db/nexus_personal_db.sql.

Run from the repository root:  python tools/build_personal_sql.py

Parts (order matters: tasks.sql references share_grants from puls_install):
  1. lib/db/puls_install.sql  - training data, protection, notes with embeddings, table_docs
  2. sql/share-policy.sql     - coach token policies (basic / extended)
  3. sql/tasks.sql            - coach tasks
  4. sql/task-delete.sql      - task deletion by the coach
  5. sql/coach-chat.sql       - coach <-> athlete chat
  6. sql/coach-chat-link.sql  - link between the coach token and the messenger
  + final self-check query (what should exist -> present true/false).

Output is English-only: source comments are stripped with a SQL tokenizer (tools/_strip.py;
strings, quoted identifiers and dollar quotes are preserved), Russian literals are replaced,
and the AI-facing documentation comes from tools/personal_db_docs_en.sql. Everything is
idempotent (create ... if not exists / create or replace): re-running after a failure is
safe. The app copies this file with the "Copy SQL" button and checks the result on the
"Database check" screen (lib/services/db_setup_check.dart - its table/function lists must
match TABLES / FUNCTIONS below).
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _strip import strip

PARTS = [
    ('01 core schema, protection, notes, AI instructions', 'lib/db/puls_install.sql'),
    ('01b schema v2: links, checks, device layer', 'sql/schema-v2.sql'),
    ('02 coach token policies', 'sql/share-policy.sql'),
    ('03 coach tasks', 'sql/tasks.sql'),
    ('04 task deletion', 'sql/task-delete.sql'),
    ('05 coach <-> athlete chat', 'sql/coach-chat.sql'),
    ('06 coach token <-> messenger link', 'sql/coach-chat-link.sql'),
    # Отзыв 21: без этих частей «Скопировать SQL» на экране проверки базы
    # создавал проект БЕЗ питания/тренировок/самочувствия и без health_inbox —
    # приложение потом писало «нет таблицы nutrition_meals», а внешний ИИ не
    # видел неотсортированных заметок.
    ('07 health sync: nutrition, fitness, self-reports, plans', 'sql/health-sync.sql'),
    ('08 health inbox: raw unsorted notes + AI table_docs entry', 'sql/health-inbox.sql'),
    ('09 shot note templates: ready-made shot review phrases (synced with the app)', 'sql/shot-note-templates.sql'),
    ('10 task drafts: free-form task ideas for the AI to assemble + table_docs for tasks', 'sql/task-drafts.sql'),
    ('11 miniapps: HTML mini-apps stored in Supabase (code + JSON data in one row)', 'sql/miniapps.sql'),
    ('12 home pc: pair the phone with the Nexus PC app, chats and task history', 'sql/home-pc.sql'),
    ('13 miniapp lifecycle: install registry + queue for physical cleanup', 'sql/miniapp-lifecycle.sql'),
    ('14 messenger personal inbox: write-only friend tokens + incoming messages', 'sql/chat-personal-inbox.sql'),
    ('15 miniapp partner grants: scoped capability tokens for provider RPCs', 'sql/miniapp-partner.sql'),
    ('16 finals: personal results and every shot (finals_my_results, finals_shots)', 'sql/finals-personal.sql'),
]

# Russian literals in code -> English; each must occur exactly once in puls_install.sql.
REPLACEMENTS = [
    ("'Установка рассчитана на ПУСТОЙ проект Supabase. В схеме public уже есть посторонние таблицы: %. Ничего не изменено. Создайте новый проект (или уберите эти таблицы), затем запустите файл снова.'",
     "'This installer is meant for an EMPTY Supabase project. The public schema already contains foreign tables: %. Nothing was changed. Create a new project (or remove those tables), then run the file again.'"),
    ("'№ 8, пневматическая винтовка 10 м'", "'No. 8, 10 m air rifle'"),
    ("'№ 9, пневматический пистолет 10 м'", "'No. 9, 10 m air pistol'"),
    ("'№ 7, малокалиберная винтовка 50 м'", "'No. 7, 50 m small-bore rifle'"),
    ("'№ 4, пистолет 25 м'", "'No. 4, 25 m pistol'"),
    ("'Пример: как записана заметка'", "'Example: how a note is stored'"),
    ("'Кратко: тема + суть + теги. Подробный текст можно оставить пустым.'",
     "'In short: topic + summary + tags. The detailed text may stay empty.'"),
    ("'Пример: подробная заметка'", "'Example: a detailed note'"),
    ("'Заметка с длинным текстом в поле content.'", "'A note with a long text in the content field.'"),
    ("'Здесь может быть любой длинный текст: разбор тренировки, выписка из правил, мысли после стрельбы. '",
     "'Any long text can go here: a training review, a rules excerpt, thoughts after shooting. '"),
    ("'Встроенный ассистент ищет по полям topic, summary, content и показывает теги и дату записи.'",
     "'The built-in assistant searches the topic, summary and content fields and shows tags and the entry date.'"),
    ("'пример',\n       array['пример', 'структура']", "'example',\n       array['example', 'structure']"),
    ("'пример',\n       array['пример', 'разбор']", "'example',\n       array['example', 'review']"),
]

TABLES = [
    'project_settings', 'target_faces', 'exercise_templates', 'training_packages', 'exercises', 'file_assets',
    'photo_import_jobs', 'shots', 'remote_athlete_sources', 'archived_packages', 'share_grants', 'share_events',
    'comments', 'training_notes', 'ai_conversation_summaries', 'notes', 'keepalive_log', 'table_docs',
    'tasks', 'task_stages', 'task_steps', 'task_clarifications', 'task_runs', 'task_run_steps', 'task_shots',
    'task_series_notes', 'task_events', 'task_reports', 'task_devices', 'coach_chat',
    'devices', 'series', 'shot_samples', 'chat_backup',
    'nutrition_meals', 'nutrition_dishes', 'fitness_workouts', 'self_reports', 'health_plans', 'test_results',
    'health_inbox',
    'shot_note_templates',
    'task_drafts',
    'miniapps',
    'miniapp_installations', 'miniapp_cleanup_queue',
    'chat_inbox_grants', 'chat_inbox_messages',
    'miniapp_partner_grants',
    'finals_my_results', 'finals_shots',
    'pc_hosts', 'pc_chats', 'pc_messages',
]
FUNCTIONS = [
    'list_public_tables', 'validate_share_token', 'get_share_policy', 'get_shared_table',
    'coach_create_task', 'coach_get_tasks', 'coach_delete_task', 'athlete_submit_run',
    'get_coach_chat', 'add_coach_chat',
    'health_sync_purge', 'health_inbox_touch',
    'shot_note_templates_touch',
    'task_drafts_touch',
    'miniapps_touch',
    'miniapp_installations_touch', 'miniapp_request_delete', 'miniapp_cleanup_done',
    'chat_inbox_issue_grant', 'chat_inbox_revoke_grant', 'chat_inbox_send',
    'miniapp_partner_issue_grant', 'miniapp_partner_revoke', 'miniapp_partner_check',
    'finals_save_result',
    'pc_messages_touch', 'pc_token_hash', 'pc_create_host', 'pc_claim_host', 'pc_poll', 'pc_reply',
]

HEADER = """-- ============================================================================
-- nexus_personal_db.sql - FULL install of a personal Nexus database in ONE file.
-- Generated by tools/build_personal_sql.py - do not edit by hand (edit the sources).
--
-- How to use: Supabase -> SQL Editor -> New query -> paste the WHOLE file -> Run.
-- Idempotent: if the run was interrupted, or you run it a second time, just run it
-- again - existing objects are left intact. The last result is a "kind / name / present" table.
-- Meant for an EMPTY Supabase project (it refuses to run next to foreign tables).
-- ============================================================================

"""


def verify():
    t = ', '.join(f"'{x}'" for x in TABLES)
    f = ', '.join(f"'{x}'" for x in FUNCTIONS)
    return f"""

-- ============================== final check ==============================
select 'table' as kind, n as name, exists (select 1 from information_schema.tables
       where table_schema = 'public' and table_name = n) as present
from unnest(array[{t}]) as n
union all
select 'function', n, exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
       where s.nspname = 'public' and p.proname = n)
from unnest(array[{f}]) as n
order by 1, 3, 2;
"""


def english_install(raw):
    """puls_install.sql: swap Russian literals and the docs / view / self-check blocks."""
    s = strip(raw)
    for old, new in REPLACEMENTS:
        if s.count(old) != 1:
            raise SystemExit('literal not found exactly once: ' + old[:50])
        s = s.replace(old, new)
    with open('tools/personal_db_docs_en.sql', encoding='utf-8') as f:
        en = strip(f.read()).strip() + '\n'
    i_view = en.index('create or replace view table_protection')
    i_chk = en.index('with required_tables')
    docs, view, chk = en[:i_view], en[i_view:i_chk], en[i_chk:]
    a = s.index('comment on table table_docs')
    end_view = s.index('order by c.relname;') + len('order by c.relname;')
    d = s.index('with required_tables')
    e = s.index('order by n;', d) + len('order by n;')
    return s[:a] + docs + view.rstrip() + s[end_view:d] + chk.rstrip() + s[e:]


def main():
    out = [HEADER]
    for title, path in PARTS:
        with open(path, encoding='utf-8') as f:
            raw = f.read()
        body = english_install(raw) if path.endswith('puls_install.sql') else strip(raw).replace("'Задание'", "'Task'")
        out.append(f"\n-- ########## {title}  ({path}) ##########\n\n{body.strip()}\n")
    out.append(verify())
    text = ''.join(out)
    left = [l for l in text.split('\n') if re.search('[А-Яа-яЁё]', l)]
    if left:
        raise SystemExit('Cyrillic left:\n' + '\n'.join(left[:20]))
    with open('lib/db/nexus_personal_db.sql', 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)
    print('ok', os.path.getsize('lib/db/nexus_personal_db.sql'), 'bytes')


if __name__ == '__main__':
    main()
