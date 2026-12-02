-- База знаний ИИ (RAG): документы и чанки, поиск через FTS.
-- Применять к личной базе Supabase; RLS — только владелец.

create table if not exists public.knowledge_documents (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title text not null,
  file_name text,
  mime text,
  size_bytes bigint,
  status text not null default 'ready',
  created_at timestamptz not null default now()
);

create table if not exists public.knowledge_chunks (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.knowledge_documents(id) on delete cascade,
  chunk_index int not null,
  content text not null,
  content_tsv tsvector generated always as (to_tsvector('russian', content)) stored,
  embedding jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index if not exists knowledge_chunks_tsv_idx on public.knowledge_chunks using gin(content_tsv);
create index if not exists knowledge_chunks_doc_idx on public.knowledge_chunks(document_id);
create index if not exists knowledge_documents_owner_idx on public.knowledge_documents(owner_id);

alter table public.knowledge_documents enable row level security;
alter table public.knowledge_chunks enable row level security;

drop policy if exists "own_documents" on public.knowledge_documents;
create policy "own_documents" on public.knowledge_documents
  for all to authenticated
  using (owner_id = auth.uid())
  with check (owner_id = auth.uid());

drop policy if exists "own_chunks" on public.knowledge_chunks;
create policy "own_chunks" on public.knowledge_chunks
  for all to authenticated
  using (exists (select 1 from public.knowledge_documents d
                 where d.id = document_id and d.owner_id = auth.uid()))
  with check (exists (select 1 from public.knowledge_documents d
                      where d.id = document_id and d.owner_id = auth.uid()));

create or replace function public.match_knowledge_chunks(query_text text, match_limit int default 5)
returns table (chunk_id uuid, document_id uuid, content text, rank real)
language sql stable
as $$
  select c.id, c.document_id, c.content,
         ts_rank(c.content_tsv, plainto_tsquery('russian', query_text)) as rank
  from public.knowledge_chunks c
  where c.content_tsv @@ plainto_tsquery('russian', query_text)
  order by rank desc
  limit match_limit;
$$;

grant execute on function public.match_knowledge_chunks(text, int) to authenticated;
