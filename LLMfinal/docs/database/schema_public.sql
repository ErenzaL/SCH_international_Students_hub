--
-- PostgreSQL database dump
--

\restrict dDZpmN6WXR82VUJO5xjMAxj2FwIMBJYiuf9qMfkm15S1hdeDrNBDhYNFEKxy30s

-- Dumped from database version 18.7 (Homebrew)
-- Dumped by pg_dump version 18.7 (Homebrew)

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: public; Type: SCHEMA; Schema: -; Owner: -
--

CREATE SCHEMA public;


--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--

COMMENT ON SCHEMA public IS 'standard public schema';


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: document_versions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.document_versions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    document_id uuid NOT NULL,
    version_number integer NOT NULL,
    extracted_text text NOT NULL,
    content_hash text NOT NULL,
    source_published_at timestamp with time zone,
    fetched_at timestamp with time zone DEFAULT now() NOT NULL,
    valid_from timestamp with time zone,
    valid_until timestamp with time zone,
    verification_status text DEFAULT 'pending_review'::text NOT NULL,
    was_approved boolean DEFAULT false NOT NULL,
    approved_by uuid,
    approved_at timestamp with time zone,
    rejected_by uuid,
    rejected_at timestamp with time zone,
    rejected_reason text,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    raw_text text,
    structured_data jsonb DEFAULT '{}'::jsonb NOT NULL,
    extraction_meta jsonb DEFAULT '{}'::jsonb NOT NULL,
    original_file jsonb,
    edited_by uuid,
    edited_at timestamp with time zone,
    review_note text,
    submitted_at timestamp with time zone,
    indexing_status text DEFAULT 'not_indexed'::text NOT NULL,
    indexed_at timestamp with time zone,
    indexing_error text,
    activation_requested_by uuid,
    activation_requested_at timestamp with time zone,
    activation_note text,
    CONSTRAINT approved_has_approval CHECK (((verification_status <> 'approved'::text) OR ((approved_at IS NOT NULL) AND was_approved))),
    CONSTRAINT document_versions_content_hash_check CHECK ((content_hash ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT document_versions_extracted_text_check CHECK ((length(btrim(extracted_text)) > 0)),
    CONSTRAINT document_versions_indexing_status_check CHECK ((indexing_status = ANY (ARRAY['not_indexed'::text, 'queued'::text, 'indexing'::text, 'indexed'::text, 'failed'::text]))),
    CONSTRAINT document_versions_verification_status_check CHECK ((verification_status = ANY (ARRAY['draft'::text, 'pending_review'::text, 'approved'::text, 'rejected'::text, 'superseded'::text]))),
    CONSTRAINT document_versions_version_number_check CHECK ((version_number > 0)),
    CONSTRAINT valid_window CHECK (((valid_until IS NULL) OR (valid_from IS NULL) OR (valid_until > valid_from)))
);


--
-- Name: activate_document_version(uuid, uuid, text, integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.activate_document_version(p_version_id uuid, p_actor uuid, p_note text, p_expected_chunks integer, p_model text) RETURNS public.document_versions
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'extensions', 'pg_temp'
    AS $$
declare
  v public.document_versions;
  v_total integer;
  v_ok integer;
begin
  select count(*),
         count(*) filter (where embedding is not null and embedding_model = p_model
                            and extensions.vector_dims(embedding) = 384)
    into v_total, v_ok
    from public.document_chunks where version_id = p_version_id;
  if p_expected_chunks is null or v_total <> p_expected_chunks or v_ok <> v_total or v_total = 0 then
    raise exception 'not_indexed: expected % chunks, found %, % valid embeddings with %',
      p_expected_chunks, v_total, v_ok, p_model using errcode = '55000';
  end if;
  v := public.approve_document_version(p_version_id, p_actor, p_note);  -- atomic switch + supersede + audit
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('version.activate', 'document_version', v.id, p_actor,
          jsonb_build_object('document_id', v.document_id, 'version_number', v.version_number,
                             'chunks', v_total, 'embedding_model', p_model,
                             'requested_at', v.activation_requested_at));
  return v;
end;
$$;


--
-- Name: announcements; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.announcements (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    document_id uuid NOT NULL,
    title text NOT NULL,
    category text NOT NULL,
    target_audience text,
    event_date date,
    deadline date,
    valid_from date,
    publication_status text DEFAULT 'draft'::text NOT NULL,
    original_language text DEFAULT 'ko'::text NOT NULL,
    source_type text DEFAULT 'manual_text'::text NOT NULL,
    evidence_note text,
    evidence_url text,
    is_test_data boolean DEFAULT false NOT NULL,
    created_by uuid,
    submitted_at timestamp with time zone,
    approved_by uuid,
    approved_at timestamp with time zone,
    rejection_reason text,
    canceled_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT announcements_evidence_url_check CHECK (((evidence_url IS NULL) OR (evidence_url ~* '^https?://'::text))),
    CONSTRAINT announcements_original_language_check CHECK ((original_language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT announcements_publication_status_check CHECK ((publication_status = ANY (ARRAY['draft'::text, 'pending_approval'::text, 'published'::text, 'rejected'::text, 'canceled'::text]))),
    CONSTRAINT announcements_source_type_check CHECK ((source_type = ANY (ARRAY['manual_text'::text, 'kakao_message'::text]))),
    CONSTRAINT announcements_title_check CHECK ((length(btrim(title)) > 0)),
    CONSTRAINT deadline_after_start CHECK (((deadline IS NULL) OR (valid_from IS NULL) OR (deadline >= valid_from)))
);


--
-- Name: approve_announcement(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.approve_announcement(p_announcement_id uuid, p_actor uuid, p_note text DEFAULT NULL::text) RETURNS public.announcements
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'extensions', 'pg_temp'
    AS $$
declare
  a public.announcements;
  v_version uuid;
begin
  perform public.assert_admin_actor(p_actor);
  select * into a from public.announcements where id = p_announcement_id for update;
  if not found then raise exception 'announcement not found' using errcode = 'P0002'; end if;
  if a.publication_status <> 'pending_approval' then
    raise exception 'invalid_state: announcement is %', a.publication_status using errcode = '55000';
  end if;

  select id into v_version from public.document_versions
   where document_id = a.document_id and verification_status = 'pending_review';
  if v_version is null then
    raise exception 'invalid_state: no pending version' using errcode = '55000';
  end if;

  perform public.approve_document_version(v_version, p_actor, p_note);

  update public.announcements
     set publication_status = 'published', approved_by = p_actor, approved_at = now()
   where id = a.id returning * into a;

  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('announcement.approve', 'announcement', a.id, p_actor, jsonb_build_object('note', p_note));
  return a;
end;
$$;


--
-- Name: approve_document_version(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.approve_document_version(p_version_id uuid, p_actor uuid, p_note text DEFAULT NULL::text) RETURNS public.document_versions
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'extensions', 'pg_temp'
    AS $$
declare
  v public.document_versions;
  d public.source_documents;
  v_missing integer;
  v_total integer;
  v_prev uuid;
begin
  perform public.assert_admin_actor(p_actor);

  select * into v from public.document_versions where id = p_version_id for update;
  if not found then raise exception 'version not found' using errcode = 'P0002'; end if;
  if v.verification_status <> 'pending_review' then
    raise exception 'invalid_state: only pending_review versions can be approved (is %)', v.verification_status
      using errcode = '55000';
  end if;
  if coalesce((v.extraction_meta ->> 'requires_field_confirmation')::boolean, false)
     and not coalesce((v.structured_data ->> 'fields_confirmed')::boolean, false) then
    raise exception 'invalid_state: OCR-derived content needs the reviewer to confirm dates, places, fees and contacts first'
      using errcode = '55000';
  end if;

  select * into d from public.source_documents where id = v.document_id for update;
  if d.is_canceled then
    raise exception 'invalid_state: document is canceled' using errcode = '55000';
  end if;

  select count(*), count(*) filter (where embedding is null)
    into v_total, v_missing
    from public.document_chunks where version_id = p_version_id;
  if v_total = 0 or v_missing > 0 then
    raise exception 'not_indexed: version has % chunks, % without embeddings', v_total, v_missing
      using errcode = '55000';
  end if;

  v_prev := d.current_version_id;
  if v_prev is not null and v_prev <> v.id then
    update public.document_versions
       set verification_status = 'superseded'
     where id = v_prev and verification_status = 'approved';
  end if;

  update public.document_versions
     set verification_status = 'approved', was_approved = true,
         approved_by = p_actor, approved_at = now(),
         rejected_by = null, rejected_at = null, rejected_reason = null,
         indexing_status = 'indexed', indexed_at = coalesce(indexed_at, now()), indexing_error = null
   where id = v.id
   returning * into v;

  update public.source_documents set current_version_id = v.id where id = d.id;
  perform public.refresh_source_status(d.source_id);

  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('version.approve', 'document_version', v.id, p_actor,
          jsonb_build_object('document_id', d.id, 'version_number', v.version_number,
                             'note', p_note, 'content_hash', v.content_hash,
                             'previous_status', 'pending_review', 'new_status', 'approved',
                             'superseded_version', v_prev));
  return v;
end;
$$;


--
-- Name: source_documents; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.source_documents (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    source_id uuid NOT NULL,
    canonical_url text,
    external_id text,
    title text NOT NULL,
    language text DEFAULT 'ko'::text NOT NULL,
    document_type text DEFAULT 'webpage'::text NOT NULL,
    current_version_id uuid,
    is_canceled boolean DEFAULT false NOT NULL,
    canceled_at timestamp with time zone,
    canceled_reason text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    archived_at timestamp with time zone,
    archived_by uuid,
    archive_reason text,
    canceled_by uuid,
    CONSTRAINT document_has_identity CHECK (((canonical_url IS NOT NULL) OR (external_id IS NOT NULL))),
    CONSTRAINT source_documents_document_type_check CHECK ((document_type = ANY (ARRAY['webpage'::text, 'notice'::text, 'pdf'::text, 'docx'::text, 'text'::text, 'screenshot'::text, 'announcement'::text, 'manual_text'::text]))),
    CONSTRAINT source_documents_language_check CHECK ((language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text])))
);


--
-- Name: archive_document(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.archive_document(p_document_id uuid, p_actor uuid, p_reason text) RETURNS public.source_documents
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare d public.source_documents;
begin
  perform public.assert_admin_actor(p_actor);
  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'a reason is required' using errcode = '22023';
  end if;
  select * into d from public.source_documents where id = p_document_id for update;
  if not found then raise exception 'document not found' using errcode = 'P0002'; end if;
  if d.archived_at is not null then raise exception 'invalid_state: already archived' using errcode = '55000'; end if;
  update public.source_documents set archived_at = now(), archived_by = p_actor, archive_reason = p_reason
   where id = d.id returning * into d;
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('document.archive', 'source_document', d.id, p_actor, jsonb_build_object('reason', p_reason, 'title', d.title));
  return d;
end;
$$;


--
-- Name: knowledge_sources; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.knowledge_sources (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    title text NOT NULL,
    original_url text,
    organization text NOT NULL,
    source_type text NOT NULL,
    authority_type text NOT NULL,
    scope text NOT NULL,
    category text NOT NULL,
    language text DEFAULT 'ko'::text NOT NULL,
    sync_frequency text DEFAULT 'manual'::text NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    status text DEFAULT 'registered'::text NOT NULL,
    is_test_data boolean DEFAULT false NOT NULL,
    last_ingestion_result jsonb,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    last_checked_at timestamp with time zone,
    config jsonb DEFAULT '{}'::jsonb NOT NULL,
    stale_after_days integer,
    last_success_at timestamp with time zone,
    last_change_at timestamp with time zone,
    archived_at timestamp with time zone,
    archived_by uuid,
    archive_reason text,
    CONSTRAINT knowledge_sources_authority_type_check CHECK ((authority_type = ANY (ARRAY['official_university'::text, 'official_government'::text, 'staff_communication'::text, 'supporter_submitted'::text, 'other'::text]))),
    CONSTRAINT knowledge_sources_language_check CHECK ((language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT knowledge_sources_organization_check CHECK ((length(btrim(organization)) > 0)),
    CONSTRAINT knowledge_sources_scope_check CHECK ((scope = ANY (ARRAY['university'::text, 'national'::text]))),
    CONSTRAINT knowledge_sources_source_type_check CHECK ((source_type = ANY (ARRAY['website'::text, 'sch_board'::text, 'pdf'::text, 'docx'::text, 'text_file'::text, 'screenshot'::text, 'manual_text'::text, 'kakao_message'::text]))),
    CONSTRAINT knowledge_sources_stale_after_days_check CHECK (((stale_after_days IS NULL) OR ((stale_after_days >= 1) AND (stale_after_days <= 3650)))),
    CONSTRAINT knowledge_sources_status_check CHECK ((status = ANY (ARRAY['registered'::text, 'fetching'::text, 'processing'::text, 'pending_review'::text, 'approved'::text, 'failed'::text, 'blocked'::text, 'inactive'::text]))),
    CONSTRAINT knowledge_sources_sync_frequency_check CHECK ((sync_frequency = ANY (ARRAY['manual'::text, 'daily'::text, 'weekly'::text]))),
    CONSTRAINT knowledge_sources_title_check CHECK ((length(btrim(title)) > 0)),
    CONSTRAINT only_websites_sync CHECK (((source_type = ANY (ARRAY['website'::text, 'sch_board'::text])) OR (sync_frequency = 'manual'::text))),
    CONSTRAINT url_is_http CHECK (((original_url IS NULL) OR (original_url ~* '^https?://'::text))),
    CONSTRAINT website_requires_url CHECK (((source_type <> ALL (ARRAY['website'::text, 'sch_board'::text])) OR (original_url IS NOT NULL)))
);


--
-- Name: archive_source(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.archive_source(p_source_id uuid, p_actor uuid, p_reason text) RETURNS public.knowledge_sources
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare s public.knowledge_sources; v_docs integer;
begin
  perform public.assert_admin_actor(p_actor);
  if p_reason is null or length(btrim(p_reason)) < 3 then
    raise exception 'a reason is required' using errcode = '22023';
  end if;
  select * into s from public.knowledge_sources where id = p_source_id for update;
  if not found then raise exception 'source not found' using errcode = 'P0002'; end if;
  if s.archived_at is not null then raise exception 'invalid_state: already archived' using errcode = '55000'; end if;
  update public.source_documents
     set archived_at = now(), archived_by = p_actor, archive_reason = 'Source archived: ' || p_reason
   where source_id = s.id and archived_at is null;
  get diagnostics v_docs = row_count;
  update public.knowledge_sources
     set archived_at = now(), archived_by = p_actor, archive_reason = p_reason, is_active = false, status = 'inactive'
   where id = s.id returning * into s;
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('source.archive', 'knowledge_source', s.id, p_actor,
          jsonb_build_object('reason', p_reason, 'title', s.title, 'documents_archived', v_docs));
  return s;
end;
$$;


--
-- Name: assert_admin_actor(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.assert_admin_actor(p_actor uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
begin
  if p_actor is null or not exists (
    select 1 from public.profiles where id = p_actor and role in ('super_admin', 'admin')
  ) then
    raise exception 'forbidden: admin role required' using errcode = '42501';
  end if;
end;
$$;


--
-- Name: support_tickets; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.support_tickets (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ticket_number bigint NOT NULL,
    student_id uuid NOT NULL,
    language text NOT NULL,
    subject text NOT NULL,
    summary text NOT NULL,
    priority text DEFAULT 'normal'::text NOT NULL,
    status text DEFAULT 'waiting'::text NOT NULL,
    assigned_to uuid,
    assigned_at timestamp with time zone,
    accepted_at timestamp with time zone,
    source_conversation_id uuid,
    shared_context jsonb DEFAULT '[]'::jsonb NOT NULL,
    consent_at timestamp with time zone NOT NULL,
    context_withdrawn_at timestamp with time zone,
    escalated boolean DEFAULT false NOT NULL,
    escalation_reason text,
    escalated_at timestamp with time zone,
    last_message_at timestamp with time zone,
    last_student_message_at timestamp with time zone,
    last_staff_message_at timestamp with time zone,
    resolved_at timestamp with time zone,
    satisfaction smallint,
    satisfaction_comment text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT assigned_status_has_assignee CHECK (((status <> ALL (ARRAY['assigned'::text, 'open'::text, 'waiting_for_student'::text])) OR (assigned_to IS NOT NULL))),
    CONSTRAINT feedback_after_resolution CHECK (((satisfaction IS NULL) OR (status = 'resolved'::text))),
    CONSTRAINT support_tickets_language_check CHECK ((language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT support_tickets_priority_check CHECK ((priority = ANY (ARRAY['low'::text, 'normal'::text, 'high'::text, 'urgent'::text]))),
    CONSTRAINT support_tickets_satisfaction_check CHECK (((satisfaction >= 1) AND (satisfaction <= 5))),
    CONSTRAINT support_tickets_satisfaction_comment_check CHECK (((satisfaction_comment IS NULL) OR (length(satisfaction_comment) <= 2000))),
    CONSTRAINT support_tickets_status_check CHECK ((status = ANY (ARRAY['waiting'::text, 'assigned'::text, 'open'::text, 'waiting_for_student'::text, 'resolved'::text]))),
    CONSTRAINT support_tickets_subject_check CHECK (((length(btrim(subject)) >= 3) AND (length(btrim(subject)) <= 200))),
    CONSTRAINT support_tickets_summary_check CHECK (((length(btrim(summary)) >= 1) AND (length(btrim(summary)) <= 4000)))
);


--
-- Name: assign_support_ticket(uuid, uuid, uuid, text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.assign_support_ticket(p_ticket_id uuid, p_supporter uuid, p_actor uuid, p_reason text DEFAULT NULL::text, p_expect_waiting boolean DEFAULT false) RETURNS public.support_tickets
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  t public.support_tickets;
  v_prev uuid;
begin
  select * into t from public.support_tickets where id = p_ticket_id for update;
  if not found then raise exception 'ticket not found' using errcode = 'P0002'; end if;
  if p_expect_waiting and t.status <> 'waiting' then
    raise exception 'conflict: ticket was already taken' using errcode = '55000';
  end if;
  if t.status = 'resolved' then
    raise exception 'invalid_state: reopen the ticket before assigning it' using errcode = '55000';
  end if;
  v_prev := t.assigned_to;
  update public.support_ticket_assignments set ended_at = now()
   where ticket_id = t.id and ended_at is null;
  if p_supporter is null then   -- back to the waiting queue
    update public.support_tickets set status = 'waiting', assigned_to = null, assigned_at = null, accepted_at = null,
           updated_at = now() where id = t.id returning * into t;
  else
    if not exists (select 1 from public.supporter_languages sl join public.profiles p on p.id = sl.supporter_id
                    where sl.supporter_id = p_supporter and sl.language_code = t.language
                      and (sl.can_support or sl.is_team_lead) and p.role in ('supporter', 'admin', 'super_admin'))
       and not exists (select 1 from public.profiles where id = p_supporter and role = 'super_admin') then
      raise exception 'forbidden: target is not authorized for % support', t.language using errcode = '42501';
    end if;
    if p_supporter = t.student_id then
      raise exception 'forbidden: a ticket cannot be assigned to its own student' using errcode = '42501';
    end if;
    update public.support_tickets
       set status = 'assigned', assigned_to = p_supporter, assigned_at = now(), accepted_at = null, updated_at = now()
     where id = t.id returning * into t;
    insert into public.support_ticket_assignments (ticket_id, supporter_id, assigned_by, reason)
    values (t.id, p_supporter, p_actor, p_reason);
  end if;
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values (case when v_prev is null then 'ticket.assign' else 'ticket.transfer' end, 'support_ticket', t.id, p_actor,
          jsonb_build_object('from', v_prev, 'to', p_supporter, 'reason', p_reason, 'language', t.language));
  return t;
end;
$$;


--
-- Name: audit_log_append_only(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.audit_log_append_only() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  raise exception 'audit_log is append-only' using errcode = '42501';
end;
$$;


--
-- Name: can_i_view_ticket(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_i_view_ticket(p_ticket uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$ select public.can_view_ticket_content(auth.uid(), p_ticket); $$;


--
-- Name: can_view_ticket_content(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_view_ticket_content(p_user uuid, p_ticket uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
  select exists (
    select 1 from public.support_tickets t
     where t.id = p_ticket
       and (t.student_id = p_user
            or (t.assigned_to = p_user and exists (
                  select 1 from public.profiles p where p.id = p_user and p.role in ('supporter', 'admin', 'super_admin')))
            or public.has_language_permission(p_user, t.language, 'lead')));
$$;


--
-- Name: cancel_announcement(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cancel_announcement(p_announcement_id uuid, p_actor uuid, p_reason text) RETURNS public.announcements
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare a public.announcements;
begin
  perform public.assert_admin_actor(p_actor);
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'a reason is required' using errcode = '22023';
  end if;
  select * into a from public.announcements where id = p_announcement_id for update;
  if not found then raise exception 'announcement not found' using errcode = 'P0002'; end if;
  if a.publication_status = 'canceled' then
    raise exception 'invalid_state: already canceled' using errcode = '55000';
  end if;

  update public.source_documents
     set is_canceled = true, canceled_at = now(), canceled_reason = p_reason
   where id = a.document_id;
  update public.announcements
     set publication_status = 'canceled', canceled_at = now()
   where id = a.id returning * into a;

  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('announcement.cancel', 'announcement', a.id, p_actor, jsonb_build_object('reason', p_reason));
  return a;
end;
$$;


--
-- Name: cancel_document(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cancel_document(p_document_id uuid, p_actor uuid, p_reason text) RETURNS public.source_documents
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare d public.source_documents;
begin
  perform public.assert_admin_actor(p_actor);
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'a reason is required' using errcode = '22023';
  end if;
  update public.source_documents
     set is_canceled = true, canceled_at = now(), canceled_reason = p_reason, canceled_by = p_actor
   where id = p_document_id
   returning * into d;
  if not found then raise exception 'document not found' using errcode = 'P0002'; end if;
  update public.announcements
     set publication_status = 'canceled', canceled_at = now()
   where document_id = p_document_id and publication_status = 'published';
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('document.cancel', 'source_document', d.id, p_actor, jsonb_build_object('reason', p_reason));
  return d;
end;
$$;


--
-- Name: agent_tasks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.agent_tasks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    agent_id text NOT NULL,
    task_type text NOT NULL,
    requested_by uuid,
    parent_task_id uuid,
    depth smallint DEFAULT 0 NOT NULL,
    language text,
    params jsonb DEFAULT '{}'::jsonb NOT NULL,
    status text DEFAULT 'queued'::text NOT NULL,
    stage text,
    cancel_requested boolean DEFAULT false NOT NULL,
    idempotency_key text,
    output jsonb,
    citations jsonb DEFAULT '[]'::jsonb NOT NULL,
    error_code text,
    error_message text,
    attempts integer DEFAULT 0 NOT NULL,
    max_attempts integer DEFAULT 3 NOT NULL,
    run_after timestamp with time zone DEFAULT now() NOT NULL,
    heartbeat_at timestamp with time zone,
    locked_by text,
    schedule_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    started_at timestamp with time zone,
    completed_at timestamp with time zone,
    progress jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT agent_tasks_agent_id_check CHECK ((agent_id ~ '^[a-z][a-z0-9-]{1,40}$'::text)),
    CONSTRAINT agent_tasks_depth_check CHECK (((depth >= 0) AND (depth <= 2))),
    CONSTRAINT agent_tasks_language_check CHECK ((language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT agent_tasks_params_check CHECK ((length((params)::text) <= 20000)),
    CONSTRAINT agent_tasks_status_check CHECK ((status = ANY (ARRAY['queued'::text, 'running'::text, 'awaiting_approval'::text, 'completed'::text, 'failed'::text, 'cancelled'::text]))),
    CONSTRAINT agent_tasks_task_type_check CHECK ((task_type ~ '^[a-z][a-z0-9_]{1,40}$'::text))
);


--
-- Name: claim_agent_task(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.claim_agent_task(p_worker text, p_stale_seconds integer DEFAULT 300) RETURNS SETOF public.agent_tasks
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
begin
  update public.agent_tasks
     set status = case when attempts < max_attempts then 'queued' else 'failed' end,
         locked_by = null, run_after = now(),
         error_code = case when attempts < max_attempts then error_code else 'interrupted' end,
         error_message = case when attempts < max_attempts then error_message
                              else 'The worker stopped while this task was running and the retry limit was reached.' end,
         completed_at = case when attempts < max_attempts then null else now() end
   where status = 'running' and coalesce(heartbeat_at, started_at, created_at) < now() - make_interval(secs => greatest(p_stale_seconds, 60));
  return query
  update public.agent_tasks t
     set status = 'running', attempts = t.attempts + 1, started_at = now(), heartbeat_at = now(), locked_by = p_worker
   where t.id = (select q.id from public.agent_tasks q
                  where q.status = 'queued' and q.run_after <= now()
                    and not exists (select 1 from public.agent_controls c where c.agent_id = q.agent_id and c.paused)
                  order by q.created_at
                  for update skip locked
                  limit 1)
  returning t.*;
end;
$$;


--
-- Name: ingestion_jobs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ingestion_jobs (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    source_id uuid,
    status text DEFAULT 'queued'::text NOT NULL,
    trigger text DEFAULT 'manual'::text NOT NULL,
    outcome text,
    document_id uuid,
    version_id uuid,
    payload jsonb DEFAULT '{}'::jsonb NOT NULL,
    error_code text,
    error_message text,
    statistics jsonb DEFAULT '{}'::jsonb NOT NULL,
    requested_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    started_at timestamp with time zone,
    completed_at timestamp with time zone,
    job_type text DEFAULT 'ingest'::text NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    max_attempts integer DEFAULT 3 NOT NULL,
    run_after timestamp with time zone DEFAULT now() NOT NULL,
    heartbeat_at timestamp with time zone,
    locked_by text,
    source_title text,
    executor text DEFAULT 'local'::text NOT NULL,
    lease_token uuid,
    lease_expires_at timestamp with time zone,
    cancel_requested boolean DEFAULT false NOT NULL,
    CONSTRAINT ingestion_jobs_executor_check CHECK ((executor = ANY (ARRAY['local'::text, 'gpu'::text]))),
    CONSTRAINT ingestion_jobs_gpu_type_check CHECK (((executor = 'local'::text) OR (job_type = ANY (ARRAY['translate_announcement'::text, 'translate_document'::text])))),
    CONSTRAINT ingestion_jobs_job_type_check CHECK ((job_type = ANY (ARRAY['ingest'::text, 'board_sync'::text, 'ocr_intake'::text, 'index_version'::text, 'translate_document'::text, 'translate_announcement'::text]))),
    CONSTRAINT ingestion_jobs_max_attempts_check CHECK (((max_attempts >= 1) AND (max_attempts <= 10))),
    CONSTRAINT ingestion_jobs_outcome_check CHECK ((outcome = ANY (ARRAY['new_version'::text, 'unchanged'::text, 'partial'::text, 'extracted'::text, 'activated'::text, 'translated'::text]))),
    CONSTRAINT ingestion_jobs_status_check CHECK ((status = ANY (ARRAY['queued'::text, 'running'::text, 'succeeded'::text, 'failed'::text]))),
    CONSTRAINT ingestion_jobs_trigger_check CHECK ((trigger = ANY (ARRAY['manual'::text, 'schedule'::text, 'retry'::text])))
);


--
-- Name: claim_gpu_job(uuid, uuid, integer, text[], integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.claim_gpu_job(p_worker uuid, p_lease_token uuid, p_lease_seconds integer, p_job_types text[], p_max_running integer DEFAULT 1) RETURNS SETOF public.ingestion_jobs
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  v_id uuid;
begin
  perform pg_advisory_xact_lock(hashtext('claim_gpu_job'));      -- one claim at a time: the limit below is exact
  perform public.expire_gpu_leases();
  if not exists (select 1 from public.gpu_workers
                  where id = p_worker and status = 'active' and expires_at > now()) then
    return;
  end if;

  return query select * from public.ingestion_jobs
   where executor = 'gpu' and status = 'running' and lease_token = p_lease_token and locked_by = 'gpu:' || p_worker;
  if found then
    return;
  end if;
  if (select count(*) from public.ingestion_jobs where executor = 'gpu' and status = 'running') >= p_max_running then
    return;
  end if;

  select id into v_id
    from public.ingestion_jobs
   where executor = 'gpu' and status = 'queued' and run_after <= now() and job_type = any (p_job_types)
     and not cancel_requested
   order by created_at
   limit 1
   for update skip locked;
  if v_id is null then
    return;
  end if;
  return query
  update public.ingestion_jobs
     set status = 'running', attempts = attempts + 1, started_at = now(), heartbeat_at = now(),
         locked_by = 'gpu:' || p_worker, lease_token = p_lease_token,
         lease_expires_at = now() + make_interval(secs => greatest(p_lease_seconds, 30))
   where id = v_id
  returning *;
end;
$$;


--
-- Name: claim_ingestion_job(text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.claim_ingestion_job(p_worker text, p_stale_seconds integer DEFAULT 900) RETURNS SETOF public.ingestion_jobs
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  v_id uuid;
begin
  update public.ingestion_jobs
     set status        = case when attempts < max_attempts then 'queued' else 'failed' end,
         locked_by     = null,
         run_after     = now(),
         error_code    = case when attempts < max_attempts then error_code else 'interrupted' end,
         error_message = case when attempts < max_attempts then error_message
                              else 'The worker stopped while this job was running and the retry limit was reached.' end,
         completed_at  = case when attempts < max_attempts then null else now() end
   where status = 'running' and executor = 'local'
     and coalesce(heartbeat_at, started_at, created_at) < now() - make_interval(secs => greatest(p_stale_seconds, 60));

  select id into v_id
    from public.ingestion_jobs
   where status = 'queued' and executor = 'local' and run_after <= now()
   order by created_at
   limit 1
   for update skip locked;
  if v_id is null then
    return;
  end if;

  return query
  update public.ingestion_jobs
     set status = 'running', attempts = attempts + 1, started_at = now(), heartbeat_at = now(), locked_by = p_worker
   where id = v_id
  returning *;
end;
$$;


--
-- Name: current_app_role(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.current_app_role() RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
  select p.role from public.profiles p where p.id = auth.uid();
$$;


--
-- Name: delete_document(uuid, uuid, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delete_document(p_document_id uuid, p_actor uuid, p_reason text, p_confirm_title text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  d public.source_documents;
  v_check jsonb;
  v_versions jsonb;
begin
  if p_actor is null or not exists (select 1 from public.profiles where id = p_actor and role = 'super_admin') then
    raise exception 'forbidden: only a super_admin can permanently delete documents' using errcode = '42501';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 then
    raise exception 'a deletion reason (at least 5 characters) is required' using errcode = '22023';
  end if;
  select * into d from public.source_documents where id = p_document_id for update;
  if not found then raise exception 'document not found' using errcode = 'P0002'; end if;
  if btrim(coalesce(p_confirm_title, '')) <> btrim(d.title) then
    raise exception 'confirmation does not match the document title' using errcode = '22023';
  end if;
  v_check := public.document_delete_check(p_document_id);
  if not (v_check ->> 'eligible')::boolean then
    raise exception 'invalid_state: %', array_to_string(array(select jsonb_array_elements_text(v_check -> 'blockers')), '; ')
      using errcode = '55000';
  end if;

  -- tombstone: what existed, who approved it, content hashes (never the content itself)
  select coalesce(jsonb_agg(jsonb_build_object('version', version_number, 'status', verification_status,
                                               'content_hash', content_hash, 'approved_by', approved_by,
                                               'approved_at', approved_at, 'created_at', created_at)
                            order by version_number), '[]')
    into v_versions from public.document_versions where document_id = d.id;
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('document.delete', 'source_document', d.id, p_actor,
          jsonb_build_object('reason', p_reason, 'title', d.title, 'source_id', d.source_id,
                             'canonical_url', d.canonical_url, 'external_id', d.external_id,
                             'versions', v_versions, 'chunks', v_check -> 'chunks',
                             'storage_files', v_check -> 'storage_files'));

  if d.canonical_url is not null or d.external_id is not null then
    insert into public.document_suppressions (source_id, canonical_url, external_id, title, reason, suppressed_by)
    values (d.source_id, d.canonical_url, d.external_id, d.title, p_reason, p_actor)
    on conflict do nothing;
  end if;

  perform set_config('app.document_delete_id', d.id::text, true);   -- transaction-local permission for the guards
  update public.source_documents set current_version_id = null where id = d.id;
  delete from public.source_documents where id = d.id;               -- versions + chunks cascade; jobs keep history
  perform set_config('app.document_delete_id', '', true);
  perform public.refresh_source_status(d.source_id);
  return v_check || jsonb_build_object('deleted', true);
end;
$$;


--
-- Name: delete_source(uuid, uuid, text, text, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.delete_source(p_source_id uuid, p_actor uuid, p_reason text, p_confirm_title text, p_confirm_destructive boolean DEFAULT false) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  s public.knowledge_sources;
  v_check jsonb;
  v_docs jsonb;
  v_canceled integer;
  r_doc record;
begin
  if p_actor is null or not exists (select 1 from public.profiles where id = p_actor and role = 'super_admin') then
    raise exception 'forbidden: only a super_admin can permanently delete sources' using errcode = '42501';
  end if;
  if p_reason is null or length(btrim(p_reason)) < 5 then
    raise exception 'a deletion reason (at least 5 characters) is required' using errcode = '22023';
  end if;
  select * into s from public.knowledge_sources where id = p_source_id for update;   -- serializes concurrent deletes
  if not found then raise exception 'source not found' using errcode = 'P0002'; end if;
  if btrim(coalesce(p_confirm_title, '')) <> btrim(s.title) then
    raise exception 'confirmation does not match the source title' using errcode = '22023';
  end if;
  -- lock this source's jobs so a worker cannot claim a queued one while we delete (claim uses SKIP LOCKED)
  perform 1 from public.ingestion_jobs where source_id = s.id and status in ('queued', 'running') for update;
  v_check := public.source_delete_check(p_source_id);
  if not (v_check ->> 'eligible')::boolean then
    raise exception 'invalid_state: %', array_to_string(array(select jsonb_array_elements_text(v_check -> 'blockers')), '; ')
      using errcode = '55000';
  end if;
  if (v_check ->> 'requires_destructive_confirmation')::boolean and not coalesce(p_confirm_destructive, false) then
    raise exception 'confirmation_required: this source has % document(s); confirm the destructive cleanup explicitly',
      v_check ->> 'documents' using errcode = '22023';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'document_id', d.id, 'title', d.title, 'canonical_url', d.canonical_url, 'external_id', d.external_id,
           'versions', (select jsonb_agg(jsonb_build_object('version', v.version_number, 'status', v.verification_status,
                                                            'content_hash', v.content_hash, 'approved_by', v.approved_by,
                                                            'approved_at', v.approved_at) order by v.version_number)
                          from public.document_versions v where v.document_id = d.id))), '[]')
    into v_docs from public.source_documents d where d.source_id = s.id;
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('source.delete', 'knowledge_source', s.id, p_actor,
          jsonb_build_object('reason', p_reason, 'title', s.title, 'organization', s.organization,
                             'source_type', s.source_type, 'original_url', s.original_url,
                             'documents', v_docs, 'chunks', v_check -> 'chunks', 'jobs', v_check -> 'jobs',
                             'storage_files', v_check -> 'storage_files'));

  -- stop queued work for this source (history kept; the worker skips jobs whose source is gone)
  update public.ingestion_jobs
     set status = 'failed', error_code = 'source_deleted', error_message = 'The source was deleted.',
         completed_at = now(), locked_by = null
   where source_id = s.id and status = 'queued';
  get diagnostics v_canceled = row_count;
  update public.ingestion_jobs set source_title = s.title where source_id = s.id;

  -- documents one by one through the existing guarded path (versions + chunks/embeddings cascade)
  for r_doc in select id from public.source_documents where source_id = s.id loop
    perform set_config('app.document_delete_id', r_doc.id::text, true);
    update public.source_documents set current_version_id = null where id = r_doc.id;
    delete from public.source_documents where id = r_doc.id;
  end loop;
  perform set_config('app.document_delete_id', '', true);
  perform set_config('app.source_delete_id', s.id::text, true);
  delete from public.knowledge_sources where id = s.id;   -- jobs keep their rows (source_id -> NULL)
  perform set_config('app.source_delete_id', '', true);
  return v_check || jsonb_build_object('deleted', true, 'queued_jobs_canceled', v_canceled);
end;
$$;


--
-- Name: document_delete_check(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.document_delete_check(p_document_id uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  d public.source_documents;
  s public.knowledge_sources;
  v_blockers text[] := '{}';
  v_versions integer;
  v_approved integer;
  v_chunks integer;
  v_vids uuid[];
  v_jids uuid[];
begin
  select * into d from public.source_documents where id = p_document_id;
  if not found then raise exception 'document not found' using errcode = 'P0002'; end if;
  select * into s from public.knowledge_sources where id = d.source_id;
  if exists (select 1 from public.announcements a where a.document_id = d.id) then
    v_blockers := array_append(v_blockers, 'announcement: this document backs an announcement; cancel the announcement instead');
  end if;
  if d.current_version_id is not null and not d.is_canceled and d.archived_at is null then
    v_blockers := array_append(v_blockers, 'published: withdraw or archive the document first');
  end if;
  select array_agg(id) into v_vids from public.document_versions where document_id = d.id;
  if exists (select 1 from public.ingestion_jobs j
              where j.status in ('queued', 'running')
                and (j.document_id = d.id
                     or (j.job_type = 'index_version' and (j.payload ->> 'version_id')::uuid = any (coalesce(v_vids, '{}'))))) then
    v_blockers := array_append(v_blockers, 'busy: an ingestion or indexing job for this document is queued or running');
  end if;
  select count(*), count(*) filter (where was_approved) into v_versions, v_approved
    from public.document_versions where document_id = d.id;
  select count(*) into v_chunks from public.document_chunks where version_id = any (coalesce(v_vids, '{}'));
  -- the document's own ingestion jobs (they reference the uploaded file too)
  select array_agg(id) into v_jids from public.ingestion_jobs
   where document_id = d.id or version_id = any (coalesce(v_vids, '{}'));
  return jsonb_build_object(
    'eligible', cardinality(v_blockers) = 0, 'blockers', to_jsonb(v_blockers),
    'title', d.title, 'source_id', d.source_id, 'source_type', s.source_type,
    'versions', v_versions, 'approved_versions', v_approved, 'chunks', v_chunks,
    'storage_files', public.exclusive_storage_paths(v_vids, v_jids),
    'is_published', d.current_version_id is not null and not d.is_canceled and d.archived_at is null,
    'is_archived', d.archived_at is not null, 'is_withdrawn', d.is_canceled,
    'suppress_reimport', d.canonical_url is not null or d.external_id is not null);
end;
$$;


--
-- Name: exclusive_storage_paths(uuid[], uuid[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.exclusive_storage_paths(p_version_ids uuid[], p_job_ids uuid[]) RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
  with mine as (
    select v.original_file ->> 'storage_path' as p from public.document_versions v
     where v.id = any (coalesce(p_version_ids, '{}')) and v.original_file ->> 'storage_path' is not null
    union
    select j.payload ->> 'storage_path' from public.ingestion_jobs j
     where j.id = any (coalesce(p_job_ids, '{}')) and j.payload ->> 'storage_path' is not null
  )
  select coalesce(jsonb_agg(m.p order by m.p), '[]'::jsonb) from mine m
   where not exists (select 1 from public.document_versions v
                      where v.original_file ->> 'storage_path' = m.p and not (v.id = any (coalesce(p_version_ids, '{}'))))
     and not exists (select 1 from public.ingestion_jobs j
                      where j.payload ->> 'storage_path' = m.p and not (j.id = any (coalesce(p_job_ids, '{}'))));
$$;


--
-- Name: expire_gpu_leases(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.expire_gpu_leases() RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  n integer;
begin
  update public.ingestion_jobs
     set status        = case when not cancel_requested and attempts < max_attempts then 'queued' else 'failed' end,
         locked_by     = null, lease_token = null, lease_expires_at = null, run_after = now(),
         error_code    = case when cancel_requested then 'cancelled'
                              when attempts < max_attempts then 'lease_expired' else 'interrupted' end,
         error_message = case when cancel_requested then 'Cancelled by an administrator.'
                              when attempts < max_attempts then 'The GPU worker went offline; the job waits for it.'
                              else 'The GPU worker stopped while this job was running and the retry limit was reached.' end,
         completed_at  = case when not cancel_requested and attempts < max_attempts then null else now() end
   where executor = 'gpu' and status = 'running' and lease_expires_at < now();
  get diagnostics n = row_count;
  return n;
end;
$$;


--
-- Name: guard_current_version(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_current_version() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  if new.current_version_id is not null
     and new.current_version_id is distinct from old.current_version_id then
    if not exists (
      select 1 from public.document_versions v
      where v.id = new.current_version_id
        and v.document_id = new.id
        and v.verification_status = 'approved'
    ) then
      raise exception 'current_version_id must reference an approved version of the same document'
        using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;


--
-- Name: guard_document_delete(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_document_delete() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  if coalesce(current_setting('app.document_delete_id', true), '') <> old.id::text then
    raise exception 'documents can only be deleted with delete_document() (archive or withdraw instead)'
      using errcode = '42501';
  end if;
  return old;
end;
$$;


--
-- Name: guard_document_translation(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_document_translation() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare v public.document_versions; d public.source_documents;
begin
  select * into v from public.document_versions where id = new.version_id;
  if v.document_id is distinct from new.document_id then
    raise exception 'translation version does not belong to the document' using errcode = '23514';
  end if;
  if tg_op = 'UPDATE' and (new.version_id <> old.version_id or new.document_id <> old.document_id
                           or new.language_code <> old.language_code) then
    raise exception 'a translation stays linked to its original version; create a new translation instead'
      using errcode = '23514';
  end if;
  if new.translation_status = 'human_approved'
     and (tg_op = 'INSERT' or old.translation_status <> 'human_approved' or old.reviewed_by is distinct from new.reviewed_by) then
    if new.is_outdated then
      raise exception 'outdated translations cannot be approved' using errcode = '55000';
    end if;
    select * into d from public.source_documents where id = new.document_id;
    if v.verification_status <> 'approved' or d.current_version_id is distinct from v.id then
      raise exception 'invalid_state: only translations of the current approved original can be approved'
        using errcode = '55000';
    end if;
    if not public.has_language_permission(new.reviewed_by, new.language_code, 'review') then
      raise exception 'forbidden: the reviewer is not assigned to review % translations', new.language_code
        using errcode = '42501';
    end if;
  end if;
  return new;
end;
$$;


--
-- Name: guard_profile_changes(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_profile_changes() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
begin
  if new.role is distinct from old.role
     and auth.uid() is not null
     and not public.is_super_admin() then
    raise exception 'only a super_admin may change roles' using errcode = '42501';
  end if;
  if new.id is distinct from old.id then
    raise exception 'profile id is immutable' using errcode = '42501';
  end if;
  return new;
end;
$$;


--
-- Name: guard_source_delete(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_source_delete() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  if coalesce(current_setting('app.source_delete_id', true), '') <> old.id::text
     and (exists (select 1 from public.source_documents d where d.source_id = old.id)
          or exists (select 1 from public.ingestion_jobs j where j.source_id = old.id)) then
    raise exception 'sources with documents or job history can only be deleted with delete_source()'
      using errcode = '42501';
  end if;
  return old;
end;
$$;


--
-- Name: guard_version_delete(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_version_delete() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  if old.was_approved
     and coalesce(current_setting('app.document_delete_id', true), '') <> old.document_id::text then
    raise exception 'previously approved versions are audit records and can only be removed with delete_document()'
      using errcode = '42501';
  end if;
  return old;
end;
$$;


--
-- Name: guard_version_immutability(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.guard_version_immutability() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  if old.verification_status in ('approved', 'superseded', 'rejected')
     and (new.extracted_text is distinct from old.extracted_text
          or new.content_hash is distinct from old.content_hash
          or new.document_id is distinct from old.document_id
          or new.version_number is distinct from old.version_number
          or new.structured_data is distinct from old.structured_data) then
    raise exception 'version % content is immutable once reviewed', old.id using errcode = '23000';
  end if;
  if old.raw_text is not null and new.raw_text is distinct from old.raw_text then
    raise exception 'version % original evidence (raw_text) is immutable', old.id using errcode = '23000';
  end if;
  if old.original_file is not null and new.original_file is distinct from old.original_file then
    raise exception 'version % original file reference is immutable', old.id using errcode = '23000';
  end if;
  return new;
end;
$$;


--
-- Name: handle_new_user(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.handle_new_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  v_lang text := new.raw_user_meta_data ->> 'preferred_language';
  v_ok boolean := v_lang in ('ko', 'en', 'id', 'vi', 'zh-CN');
begin
  insert into public.profiles (id, email, display_name, role, preferred_language, preferred_language_confirmed)
  values (
    new.id,
    new.email,
    coalesce(nullif(left(btrim(new.raw_user_meta_data ->> 'display_name'), 80), ''), split_part(new.email, '@', 1)),
    'student',                                   -- never trust client metadata for roles
    case when v_ok then v_lang else 'en' end,
    coalesce(v_ok, false)
  )
  on conflict (id) do nothing;
  return new;
end;
$$;


--
-- Name: has_language_permission(uuid, text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.has_language_permission(p_user uuid, p_lang text, p_perm text) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
  select coalesce(
    (select role = 'super_admin' from public.profiles where id = p_user), false)
    or exists (
      select 1 from public.supporter_languages sl join public.profiles p on p.id = sl.supporter_id
       where sl.supporter_id = p_user and sl.language_code = p_lang
         and p.role in ('supporter', 'admin')
         and case p_perm when 'support' then sl.can_support or sl.is_team_lead
                         when 'review'  then sl.can_review_translations or sl.is_team_lead
                         when 'lead'    then sl.is_team_lead
                         when 'any'     then true
                         else false end);
$$;


--
-- Name: is_admin(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_admin() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$ select coalesce(public.current_app_role() in ('super_admin', 'admin'), false); $$;


--
-- Name: is_staff(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_staff() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$ select coalesce(public.current_app_role() in ('super_admin', 'admin', 'supporter'), false); $$;


--
-- Name: is_super_admin(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_super_admin() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$ select coalesce(public.current_app_role() = 'super_admin', false); $$;


--
-- Name: knowledge_stats(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.knowledge_stats() RETURNS jsonb
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
  select jsonb_build_object(
    'sources_total',        (select count(*) from public.knowledge_sources),
    'sources_active',       (select count(*) from public.knowledge_sources where is_active),
    'sources_failed',       (select count(*) from public.knowledge_sources where status in ('failed', 'blocked')),
    'versions_pending',     (select count(*) from public.document_versions where verification_status = 'pending_review'),
    'versions_draft',       (select count(*) from public.document_versions where verification_status = 'draft'),
    'documents_approved',   (select count(*) from public.source_documents where current_version_id is not null and not is_canceled),
    'jobs_failed',          (select count(*) from public.ingestion_jobs where status = 'failed'),
    'jobs_queued',          (select count(*) from public.ingestion_jobs where status in ('queued', 'running')),
    'searchable_chunks',    (select count(*) from public.searchable_chunks),
    'latest_success_at',    (select max(last_success_at) from public.knowledge_sources)
  );
$$;


--
-- Name: llm_counter_take(date, text, integer); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.llm_counter_take(p_day date, p_key text, p_limit integer) RETURNS boolean
    LANGUAGE plpgsql
    SET search_path TO 'public'
    AS $$
declare took boolean;
begin
  insert into public.llm_daily_counters as c (day, key, used) values (p_day, p_key, 1)
  on conflict (day, key) do update set used = c.used + 1, updated_at = now()
    where p_limit <= 0 or c.used < p_limit
  returning true into took;
  return coalesce(took, false);
end;
$$;


--
-- Name: llm_usage_add(date, text, text, text, text, boolean, bigint, bigint, bigint, numeric, boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.llm_usage_add(p_day date, p_lane text, p_provider text, p_model text, p_purpose text, p_ok boolean, p_input bigint, p_output bigint, p_thinking bigint, p_cost numeric, p_priced boolean) RETURNS void
    LANGUAGE sql
    SET search_path TO 'public'
    AS $$
  insert into public.llm_usage_daily as u (day, lane, provider, model, purpose, attempts, ok, failed, input_tokens,
                                           output_tokens, thinking_tokens, est_cost_usd, priced)
  values (p_day, p_lane, p_provider, p_model, p_purpose, 1, case when p_ok then 1 else 0 end,
          case when p_ok then 0 else 1 end, greatest(coalesce(p_input, 0), 0), greatest(coalesce(p_output, 0), 0),
          greatest(coalesce(p_thinking, 0), 0), greatest(coalesce(p_cost, 0), 0), coalesce(p_priced, false))
  on conflict (day, lane, provider, model, purpose) do update set
    attempts = u.attempts + 1,
    ok = u.ok + excluded.ok,
    failed = u.failed + excluded.failed,
    input_tokens = u.input_tokens + excluded.input_tokens,
    output_tokens = u.output_tokens + excluded.output_tokens,
    thinking_tokens = u.thinking_tokens + excluded.thinking_tokens,
    est_cost_usd = u.est_cost_usd + excluded.est_cost_usd,
    priced = u.priced and excluded.priced,
    updated_at = now();
$$;


--
-- Name: my_language_permission(text, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.my_language_permission(p_lang text, p_perm text) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$ select public.has_language_permission(auth.uid(), p_lang, p_perm); $$;


--
-- Name: refresh_source_status(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.refresh_source_status(p_source_id uuid) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  v_active boolean;
  v_new text;
begin
  select is_active into v_active from public.knowledge_sources where id = p_source_id;
  if not found then return; end if;

  if not v_active then
    v_new := 'inactive';
  elsif exists (
    select 1 from public.document_versions v join public.source_documents d on d.id = v.document_id
    where d.source_id = p_source_id and v.verification_status = 'pending_review'
  ) then
    v_new := 'pending_review';
  elsif exists (
    select 1 from public.source_documents d where d.source_id = p_source_id and d.current_version_id is not null
  ) then
    v_new := 'approved';
  else
    v_new := 'registered';
  end if;

  update public.knowledge_sources
     set status = v_new
   where id = p_source_id and status <> v_new
     and status not in ('fetching', 'processing');
end;
$$;


--
-- Name: reject_announcement(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.reject_announcement(p_announcement_id uuid, p_actor uuid, p_reason text) RETURNS public.announcements
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  a public.announcements;
  v_version uuid;
begin
  perform public.assert_admin_actor(p_actor);
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'a rejection reason is required' using errcode = '22023';
  end if;
  select * into a from public.announcements where id = p_announcement_id for update;
  if not found then raise exception 'announcement not found' using errcode = 'P0002'; end if;
  if a.publication_status <> 'pending_approval' then
    raise exception 'invalid_state: announcement is %', a.publication_status using errcode = '55000';
  end if;

  select id into v_version from public.document_versions
   where document_id = a.document_id and verification_status = 'pending_review';
  if v_version is not null then
    perform public.reject_document_version(v_version, p_actor, p_reason);
  end if;

  update public.announcements
     set publication_status = 'rejected', rejection_reason = p_reason
   where id = a.id returning * into a;

  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('announcement.reject', 'announcement', a.id, p_actor, jsonb_build_object('reason', p_reason));
  return a;
end;
$$;


--
-- Name: reject_document_version(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.reject_document_version(p_version_id uuid, p_actor uuid, p_reason text) RETURNS public.document_versions
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  v public.document_versions;
  d public.source_documents;
begin
  perform public.assert_admin_actor(p_actor);
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'a rejection reason is required' using errcode = '22023';
  end if;

  select * into v from public.document_versions where id = p_version_id for update;
  if not found then raise exception 'version not found' using errcode = 'P0002'; end if;
  if v.verification_status not in ('pending_review', 'draft') then
    raise exception 'invalid_state: only draft/pending versions can be rejected (is %)', v.verification_status
      using errcode = '55000';
  end if;

  update public.document_versions
     set verification_status = 'rejected', rejected_by = p_actor, rejected_at = now(), rejected_reason = p_reason
   where id = v.id
   returning * into v;

  select * into d from public.source_documents where id = v.document_id;
  perform public.refresh_source_status(d.source_id);

  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('version.reject', 'document_version', v.id, p_actor,
          jsonb_build_object('document_id', d.id, 'version_number', v.version_number, 'reason', p_reason));
  return v;
end;
$$;


--
-- Name: replace_version_chunks(uuid, jsonb); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.replace_version_chunks(p_version_id uuid, p_chunks jsonb) RETURNS integer
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'extensions', 'pg_temp'
    AS $$
declare
  v_count integer;
begin
  if not exists (select 1 from public.document_versions where id = p_version_id) then
    raise exception 'version not found' using errcode = 'P0002';
  end if;
  if jsonb_typeof(p_chunks) <> 'array' then
    raise exception 'p_chunks must be a JSON array' using errcode = '22023';
  end if;
  delete from public.document_chunks where version_id = p_version_id;
  insert into public.document_chunks (version_id, chunk_index, heading, content, content_hash, token_count,
                                      page_start, page_end, chunk_strategy, embedding, embedding_model)
  select p_version_id, (c ->> 'chunk_index')::integer, c ->> 'heading', c ->> 'content', c ->> 'content_hash',
         (c ->> 'token_count')::integer, (c ->> 'page_start')::integer, (c ->> 'page_end')::integer,
         coalesce(c ->> 'chunk_strategy', 'v1'),
         case when jsonb_typeof(c -> 'embedding') = 'array' then (c ->> 'embedding')::extensions.vector(384) end,
         case when jsonb_typeof(c -> 'embedding') = 'array' then c ->> 'embedding_model' end
    from jsonb_array_elements(p_chunks) c;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;


--
-- Name: request_version_changes(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.request_version_changes(p_version_id uuid, p_actor uuid, p_note text) RETURNS public.document_versions
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  v public.document_versions;
  d public.source_documents;
begin
  perform public.assert_admin_actor(p_actor);
  if p_note is null or length(btrim(p_note)) < 3 then
    raise exception 'a note explaining the requested changes is required' using errcode = '22023';
  end if;
  select * into v from public.document_versions where id = p_version_id for update;
  if not found then raise exception 'version not found' using errcode = 'P0002'; end if;
  if v.verification_status <> 'pending_review' then
    raise exception 'invalid_state: only pending_review versions can be sent back (is %)', v.verification_status
      using errcode = '55000';
  end if;
  update public.document_versions
     set verification_status = 'draft', review_note = p_note
   where id = v.id returning * into v;
  select * into d from public.source_documents where id = v.document_id;
  perform public.refresh_source_status(d.source_id);
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('version.request_changes', 'document_version', v.id, p_actor,
          jsonb_build_object('document_id', d.id, 'version_number', v.version_number, 'note', p_note,
                             'previous_status', 'pending_review', 'new_status', 'draft'));
  return v;
end;
$$;


--
-- Name: restore_document(uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.restore_document(p_document_id uuid, p_actor uuid, p_note text DEFAULT NULL::text) RETURNS public.source_documents
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare d public.source_documents;
begin
  perform public.assert_admin_actor(p_actor);
  select * into d from public.source_documents where id = p_document_id for update;
  if not found then raise exception 'document not found' using errcode = 'P0002'; end if;
  if d.archived_at is null and not d.is_canceled then
    raise exception 'invalid_state: document is neither archived nor withdrawn' using errcode = '55000';
  end if;
  if exists (select 1 from public.announcements a where a.document_id = d.id) then
    raise exception 'invalid_state: announcement documents cannot be restored; publish a new announcement'
      using errcode = '55000';
  end if;
  update public.source_documents
     set archived_at = null, archived_by = null, archive_reason = null,
         is_canceled = false, canceled_at = null, canceled_reason = null, canceled_by = null
   where id = d.id returning * into d;
  perform public.refresh_source_status(d.source_id);
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('document.restore', 'source_document', d.id, p_actor, jsonb_build_object('note', p_note));
  return d;
end;
$$;


--
-- Name: restore_source(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.restore_source(p_source_id uuid, p_actor uuid) RETURNS public.knowledge_sources
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare s public.knowledge_sources; v_docs integer;
begin
  perform public.assert_admin_actor(p_actor);
  select * into s from public.knowledge_sources where id = p_source_id for update;
  if not found then raise exception 'source not found' using errcode = 'P0002'; end if;
  if s.archived_at is null then raise exception 'invalid_state: source is not archived' using errcode = '55000'; end if;
  update public.source_documents
     set archived_at = null, archived_by = null, archive_reason = null
   where source_id = s.id and archived_at = s.archived_at;
  get diagnostics v_docs = row_count;
  update public.knowledge_sources
     set archived_at = null, archived_by = null, archive_reason = null, is_active = true
   where id = s.id returning * into s;
  perform public.refresh_source_status(s.id);
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('source.restore', 'knowledge_source', s.id, p_actor, jsonb_build_object('documents_restored', v_docs));
  select * into s from public.knowledge_sources where id = s.id;
  return s;
end;
$$;


--
-- Name: rollback_document_version(uuid, uuid, uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.rollback_document_version(p_document_id uuid, p_version_id uuid, p_actor uuid, p_note text DEFAULT NULL::text) RETURNS public.source_documents
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  d public.source_documents;
  v public.document_versions;
  v_prev uuid;
begin
  perform public.assert_admin_actor(p_actor);

  select * into d from public.source_documents where id = p_document_id for update;
  if not found then raise exception 'document not found' using errcode = 'P0002'; end if;
  if d.is_canceled then raise exception 'invalid_state: document is canceled' using errcode = '55000'; end if;

  select * into v from public.document_versions where id = p_version_id and document_id = p_document_id for update;
  if not found then raise exception 'version not found for document' using errcode = 'P0002'; end if;
  if not v.was_approved then
    raise exception 'invalid_state: only previously approved versions can be restored' using errcode = '55000';
  end if;
  if d.current_version_id = v.id then
    raise exception 'invalid_state: version is already current' using errcode = '55000';
  end if;
  if not exists (select 1 from public.document_chunks where version_id = v.id)
     or exists (select 1 from public.document_chunks where version_id = v.id and embedding is null) then
    raise exception 'not_indexed: restored version has no complete embeddings' using errcode = '55000';
  end if;

  v_prev := d.current_version_id;
  if v_prev is not null then
    update public.document_versions set verification_status = 'superseded' where id = v_prev;
  end if;
  update public.document_versions
     set verification_status = 'approved', approved_by = p_actor, approved_at = now()
   where id = v.id;
  update public.source_documents set current_version_id = v.id where id = d.id returning * into d;
  perform public.refresh_source_status(d.source_id);

  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('document.rollback', 'source_document', d.id, p_actor,
          jsonb_build_object('from_version', v_prev, 'to_version', v.id, 'note', p_note));
  return d;
end;
$$;


--
-- Name: route_support_ticket(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.route_support_ticket(p_ticket_id uuid) RETURNS public.support_tickets
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  t public.support_tickets;
  v_sup uuid;
begin
  select * into t from public.support_tickets where id = p_ticket_id for update;
  if not found then raise exception 'ticket not found' using errcode = 'P0002'; end if;
  if t.status <> 'waiting' then return t; end if;
  perform pg_advisory_xact_lock(hashtext('support-route:' || t.language));

  select sl.supporter_id into v_sup
    from public.supporter_languages sl
    join public.profiles p on p.id = sl.supporter_id and p.role in ('supporter', 'admin')
    left join public.support_agent_status s on s.supporter_id = sl.supporter_id
   where sl.language_code = t.language and sl.can_support
     and coalesce(s.is_available, true)
     and sl.supporter_id <> t.student_id
     and (select count(*) from public.support_tickets x
           where x.assigned_to = sl.supporter_id and x.status in ('assigned', 'open', 'waiting_for_student'))
         < coalesce(s.max_active_tickets, 10)
   order by (select count(*) from public.support_tickets x
              where x.assigned_to = sl.supporter_id and x.status in ('assigned', 'open', 'waiting_for_student')),
            (select max(a.assigned_at) from public.support_ticket_assignments a where a.supporter_id = sl.supporter_id)
              nulls first,
            sl.supporter_id
   limit 1;
  if v_sup is null then
    return t;   -- stays in the waiting queue
  end if;

  update public.support_tickets
     set status = 'assigned', assigned_to = v_sup, assigned_at = now(), accepted_at = null, updated_at = now()
   where id = t.id returning * into t;
  insert into public.support_ticket_assignments (ticket_id, supporter_id, assigned_by, reason)
  values (t.id, v_sup, null, 'automatic routing');
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('ticket.assign', 'support_ticket', t.id, null,
          jsonb_build_object('to', v_sup, 'language', t.language, 'by', 'router'));
  return t;
end;
$$;


--
-- Name: search_knowledge(extensions.vector, text[], text, text, integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.search_knowledge(p_query_embedding extensions.vector, p_query_tokens text[], p_model text, p_category text DEFAULT NULL::text, p_match_count integer DEFAULT 5, p_mode text DEFAULT 'hybrid'::text) RETURNS TABLE(chunk_id uuid, document_id uuid, version_id uuid, document_title text, heading text, passage text, page integer, similarity double precision, keyword_rank double precision, score double precision, source_url text, organization text, authority_type text, scope text, category text, source_published_at timestamp with time zone, verified_at timestamp with time zone, language text)
    LANGUAGE sql STABLE
    SET search_path TO 'public', 'extensions', 'pg_temp'
    AS $$
  select r.chunk_id, r.document_id, r.version_id, r.document_title, r.heading, r.passage, r.page, r.similarity,
         r.keyword_rank, r.score, r.source_url, r.organization, r.authority_type, r.scope, r.category,
         r.source_published_at, r.verified_at, r.language
    from public.search_knowledge_v2(p_query_embedding, p_query_tokens, null, p_model, p_category, null, null,
                                    p_match_count, p_mode) r;
$$;


--
-- Name: search_knowledge_v2(extensions.vector, text[], text[], text, text, text, text[], integer, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.search_knowledge_v2(p_query_embedding extensions.vector, p_query_tokens text[], p_exact_terms text[], p_model text, p_category text DEFAULT NULL::text, p_scope text DEFAULT NULL::text, p_authority text[] DEFAULT NULL::text[], p_match_count integer DEFAULT 5, p_mode text DEFAULT 'hybrid'::text) RETURNS TABLE(chunk_id uuid, document_id uuid, version_id uuid, source_id uuid, document_title text, heading text, passage text, page integer, similarity double precision, keyword_rank double precision, exact_match boolean, score double precision, source_url text, organization text, authority_type text, scope text, category text, source_type text, source_published_at timestamp with time zone, verified_at timestamp with time zone, valid_until timestamp with time zone, stale_after_days integer, language text)
    LANGUAGE plpgsql STABLE
    SET search_path TO 'public', 'extensions', 'pg_temp'
    AS $_$
declare
  v_limit integer := least(greatest(coalesce(p_match_count, 5), 1), 50);
  v_pool  integer := least(greatest(coalesce(p_match_count, 5), 1), 50) * 4;
  v_tsq   tsquery;
  v_patterns text[];
  v_exact text[];
begin
  if p_mode not in ('hybrid', 'vector', 'keyword') then
    raise exception 'invalid mode %', p_mode using errcode = '22023';
  end if;

  if p_query_tokens is not null and cardinality(p_query_tokens) > 0 and p_mode <> 'vector' then
    v_tsq := to_tsquery('simple', array_to_string(
      array(select '''' || replace(t, '''', '''''') || '''' from unnest(p_query_tokens) t), ' | '));
    v_patterns := array(
      select '%' || replace(replace(replace(t, '\', '\\'), '%', '\%'), '_', '\_') || '%'
        from unnest(p_query_tokens) t where length(t) >= 2);
  end if;
  -- only plain identifier characters are accepted, so the regex below cannot be injected
  if p_exact_terms is not null and p_mode <> 'vector' then
    v_exact := array(
      select '(^|[^[:alnum:]])' || t || '($|[^[:alnum:]])'
        from unnest(p_exact_terms) t where t ~ '^[A-Za-z0-9]+([ -][A-Za-z0-9]+)*$' and length(t) between 2 and 40);
    if cardinality(v_exact) = 0 then v_exact := null; end if;
  end if;

  return query
  with base as (
    select sc.* from public.searchable_chunks sc
     where (p_category is null or sc.category = p_category)
       and (p_scope is null or sc.scope = p_scope)
       and (p_authority is null or sc.authority_type = any (p_authority))
  ),
  vec as (
    select b.chunk_id as id,
           1 - (b.embedding <=> p_query_embedding) as sim,
           row_number() over (order by b.embedding <=> p_query_embedding) as rn
      from base b
     where p_mode <> 'keyword' and p_query_embedding is not null
       and b.embedding is not null and b.embedding_model = p_model
     order by b.embedding <=> p_query_embedding
     limit v_pool
  ),
  kw_raw as (
    select b.chunk_id as id,
           (coalesce(ts_rank_cd(b.search_tsv, v_tsq), 0)
            + case when v_patterns is not null and b.content ilike any (v_patterns) then 0.1 else 0 end
            + case when v_exact is not null and exists (
                     select 1 from unnest(v_exact) e where (coalesce(b.heading, '') || ' ' || b.content) ~* e)
                   then 1.0 else 0 end)::double precision as rank,
           (v_exact is not null and exists (
              select 1 from unnest(v_exact) e where (coalesce(b.heading, '') || ' ' || b.content) ~* e)) as exact
      from base b
     where p_mode <> 'vector'
       and ((v_tsq is not null and b.search_tsv @@ v_tsq)
            or (v_patterns is not null and b.content ilike any (v_patterns))
            or (v_exact is not null and exists (
                  select 1 from unnest(v_exact) e where (coalesce(b.heading, '') || ' ' || b.content) ~* e)))
  ),
  kw as (
    select k.id, k.rank, k.exact, row_number() over (order by k.rank desc, k.id) as rn
      from kw_raw k order by k.rank desc limit v_pool
  ),
  fused as (
    select coalesce(vec.id, kw.id) as id, vec.sim, kw.rank as kwr, coalesce(kw.exact, false) as ex,
           coalesce(1.0 / (60 + vec.rn), 0) + coalesce(1.0 / (60 + kw.rn), 0) as rrf
      from vec full join kw on kw.id = vec.id
  )
  select b.chunk_id, b.document_id, b.version_id, b.source_id, b.document_title, b.heading, b.content,
         b.page_start, f.sim::double precision, f.kwr::double precision, f.ex,
         (f.rrf + case when b.authority_type in ('official_government', 'official_university') then 0.001 else 0 end)
           ::double precision,
         coalesce(b.canonical_url, b.original_url), b.organization, b.authority_type, b.scope, b.category,
         b.source_type, b.source_published_at, b.verified_at, b.valid_until, b.stale_after_days, b.document_language
    from fused f
    join base b on b.chunk_id = f.id
   order by 12 desc, b.chunk_id
   limit v_limit;
end;
$_$;


--
-- Name: set_updated_at(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.set_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
begin
  new.updated_at = now();
  return new;
end;
$$;


--
-- Name: source_delete_check(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.source_delete_check(p_source_id uuid) RETURNS jsonb
    LANGUAGE plpgsql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  s public.knowledge_sources;
  v_blockers text[] := '{}';
  v_docs integer; v_published integer; v_ann integer; v_versions integer; v_approved integer;
  v_chunks integer; v_indexed integer; v_searchable integer; v_running integer; v_queued integer; v_jobs integer;
  v_vids uuid[]; v_jids uuid[];
begin
  select * into s from public.knowledge_sources where id = p_source_id;
  if not found then raise exception 'source not found' using errcode = 'P0002'; end if;
  select count(*), count(*) filter (where current_version_id is not null and not is_canceled and archived_at is null)
    into v_docs, v_published from public.source_documents where source_id = s.id;
  select count(*) into v_ann from public.announcements a join public.source_documents d on d.id = a.document_id
   where d.source_id = s.id;
  select array_agg(v.id), count(*), count(*) filter (where v.was_approved)
    into v_vids, v_versions, v_approved
    from public.document_versions v join public.source_documents d on d.id = v.document_id where d.source_id = s.id;
  select count(*), count(*) filter (where embedding is not null) into v_chunks, v_indexed
    from public.document_chunks where version_id = any (coalesce(v_vids, '{}'));
  select count(*) into v_searchable from public.searchable_chunks where source_id = s.id;
  select array_agg(id), count(*), count(*) filter (where status = 'running'), count(*) filter (where status = 'queued')
    into v_jids, v_jobs, v_running, v_queued from public.ingestion_jobs where source_id = s.id;
  if v_published > 0 then
    v_blockers := array_append(v_blockers, format('published: %s document(s) are live; withdraw or archive them (or archive the source) first', v_published));
  end if;
  if v_ann > 0 then
    v_blockers := array_append(v_blockers, 'announcement: this source backs announcements; cancel those announcements instead');
  end if;
  if v_running > 0 then
    v_blockers := array_append(v_blockers, 'busy: a job for this source is running; try again when it finishes');
  end if;
  return jsonb_build_object(
    'eligible', cardinality(v_blockers) = 0, 'blockers', to_jsonb(v_blockers),
    'title', s.title, 'organization', s.organization, 'source_type', s.source_type,
    'is_active', s.is_active, 'is_archived', s.archived_at is not null,
    'documents', v_docs, 'published_documents', v_published, 'versions', v_versions, 'approved_versions', v_approved,
    'chunks', v_chunks, 'indexed_chunks', v_indexed, 'searchable_chunks', v_searchable, 'is_searchable', v_searchable > 0,
    'jobs', v_jobs, 'queued_jobs', v_queued, 'running_jobs', v_running,
    'storage_files', public.exclusive_storage_paths(v_vids, v_jids),
    'requires_destructive_confirmation', v_docs > 0,
    'recommended_action', case when v_docs > 0 then 'archive' else 'delete' end);
end;
$$;


--
-- Name: storage_overview(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.storage_overview() RETURNS TABLE(table_name text, total_bytes bigint, table_bytes bigint, index_bytes bigint, row_estimate bigint)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_catalog', 'pg_temp'
    AS $$
  select c.relname::text, pg_total_relation_size(c.oid), pg_table_size(c.oid), pg_indexes_size(c.oid),
         greatest(c.reltuples, 0)::bigint
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r'
  union all
  select '(database)', pg_database_size(current_database()), null, null, null
$$;


--
-- Name: submit_announcement(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.submit_announcement(p_announcement_id uuid, p_actor uuid) RETURNS public.announcements
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  a public.announcements;
  v_role text;
begin
  select role into v_role from public.profiles where id = p_actor;
  if v_role is null or v_role = 'student' then
    raise exception 'forbidden: staff role required' using errcode = '42501';
  end if;

  select * into a from public.announcements where id = p_announcement_id for update;
  if not found then raise exception 'announcement not found' using errcode = 'P0002'; end if;
  if v_role = 'supporter' and a.created_by is distinct from p_actor then
    raise exception 'forbidden: supporters may only submit their own announcements' using errcode = '42501';
  end if;
  if a.publication_status not in ('draft', 'rejected') then
    raise exception 'invalid_state: announcement is %', a.publication_status using errcode = '55000';
  end if;

  update public.document_versions
     set verification_status = 'pending_review'
   where document_id = a.document_id and verification_status = 'draft';
  if not found then
    raise exception 'invalid_state: no draft version to submit' using errcode = '55000';
  end if;

  update public.announcements
     set publication_status = 'pending_approval', submitted_at = now(), rejection_reason = null
   where id = a.id returning * into a;

  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('announcement.submit', 'announcement', a.id, p_actor, '{}'::jsonb);
  return a;
end;
$$;


--
-- Name: submit_version_for_review(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.submit_version_for_review(p_version_id uuid, p_actor uuid) RETURNS public.document_versions
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
declare
  v public.document_versions;
  d public.source_documents;
  v_role text;
begin
  select role into v_role from public.profiles where id = p_actor;
  if v_role is null or v_role = 'student' then
    raise exception 'forbidden: staff role required' using errcode = '42501';
  end if;
  select * into v from public.document_versions where id = p_version_id for update;
  if not found then raise exception 'version not found' using errcode = 'P0002'; end if;
  if v_role = 'supporter' and v.created_by is distinct from p_actor then
    raise exception 'forbidden: supporters may only submit their own submissions' using errcode = '42501';
  end if;
  if v.verification_status <> 'draft' then
    raise exception 'invalid_state: only draft versions can be submitted (is %)', v.verification_status
      using errcode = '55000';
  end if;
  update public.document_versions
     set verification_status = 'pending_review', submitted_at = now()
   where id = v.id returning * into v;
  select * into d from public.source_documents where id = v.document_id;
  perform public.refresh_source_status(d.source_id);
  insert into public.audit_log (action, entity_type, entity_id, actor_id, details)
  values ('version.submit', 'document_version', v.id, p_actor,
          jsonb_build_object('document_id', d.id, 'version_number', v.version_number,
                             'previous_status', 'draft', 'new_status', 'pending_review'));
  return v;
end;
$$;


--
-- Name: admin_notifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.admin_notifications (
    id bigint NOT NULL,
    kind text NOT NULL,
    severity text DEFAULT 'info'::text NOT NULL,
    title text NOT NULL,
    message text,
    entity_type text,
    entity_id uuid,
    link text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT admin_notifications_severity_check CHECK ((severity = ANY (ARRAY['info'::text, 'warning'::text, 'error'::text])))
);


--
-- Name: admin_notifications_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.admin_notifications ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.admin_notifications_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: agent_controls; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.agent_controls (
    agent_id text NOT NULL,
    paused boolean DEFAULT false NOT NULL,
    note text,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT agent_controls_agent_id_check CHECK ((agent_id ~ '^[a-z][a-z0-9-]{1,40}$'::text)),
    CONSTRAINT agent_controls_note_check CHECK ((length(note) <= 500))
);


--
-- Name: agent_schedules; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.agent_schedules (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    agent_id text NOT NULL,
    task_type text NOT NULL,
    params jsonb DEFAULT '{}'::jsonb NOT NULL,
    enabled boolean DEFAULT false NOT NULL,
    interval_minutes integer DEFAULT 1440 NOT NULL,
    state jsonb DEFAULT '{}'::jsonb NOT NULL,
    last_run_at timestamp with time zone,
    last_success_at timestamp with time zone,
    next_run_at timestamp with time zone,
    last_error text,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT agent_schedules_interval_minutes_check CHECK (((interval_minutes >= 60) AND (interval_minutes <= 10080)))
);


--
-- Name: agent_task_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.agent_task_events (
    id bigint NOT NULL,
    task_id uuid NOT NULL,
    agent_id text NOT NULL,
    step text NOT NULL,
    tool text,
    message text NOT NULL,
    data jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT agent_task_events_message_check CHECK ((length(message) <= 2000))
);


--
-- Name: agent_task_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.agent_task_events ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.agent_task_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: ai_conversations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_conversations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    user_id uuid NOT NULL,
    title text DEFAULT 'New conversation'::text NOT NULL,
    language text NOT NULL,
    is_private boolean DEFAULT false NOT NULL,
    message_count integer DEFAULT 0 NOT NULL,
    last_message_at timestamp with time zone,
    last_message_preview text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ai_conversations_language_check CHECK ((language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT ai_conversations_title_check CHECK (((length(btrim(title)) >= 1) AND (length(btrim(title)) <= 200)))
);


--
-- Name: ai_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ai_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    conversation_id uuid NOT NULL,
    role text NOT NULL,
    content text NOT NULL,
    language text NOT NULL,
    citations jsonb DEFAULT '[]'::jsonb NOT NULL,
    metadata jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ai_messages_content_check CHECK (((length(content) >= 1) AND (length(content) <= 8000))),
    CONSTRAINT ai_messages_language_check CHECK ((language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT ai_messages_role_check CHECK ((role = ANY (ARRAY['user'::text, 'assistant'::text])))
);


--
-- Name: allowed_source_domains; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.allowed_source_domains (
    domain text NOT NULL,
    note text,
    added_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT allowed_source_domains_domain_check CHECK ((domain ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$'::text))
);


--
-- Name: announcement_translations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.announcement_translations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    announcement_id uuid NOT NULL,
    language_code text NOT NULL,
    title text NOT NULL,
    body text NOT NULL,
    translation_status text DEFAULT 'machine_draft'::text NOT NULL,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    source_content_hash text,
    is_outdated boolean DEFAULT false NOT NULL,
    review_note text,
    original_verified_by uuid,
    original_verified_at timestamp with time zone,
    last_edited_by uuid,
    last_edited_at timestamp with time zone,
    submitted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    provider text,
    model text,
    generated_at timestamp with time zone,
    warnings jsonb DEFAULT '[]'::jsonb NOT NULL,
    CONSTRAINT announcement_translations_body_check CHECK (((translation_status = 'todo'::text) OR (length(btrim(body)) > 0))),
    CONSTRAINT announcement_translations_language_code_check CHECK ((language_code = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT announcement_translations_title_check CHECK (((translation_status = 'todo'::text) OR (length(btrim(title)) > 0))),
    CONSTRAINT announcement_translations_translation_status_check CHECK ((translation_status = ANY (ARRAY['todo'::text, 'machine_draft'::text, 'needs_review'::text, 'in_review'::text, 'changes_requested'::text, 'human_approved'::text, 'rejected'::text]))),
    CONSTRAINT approved_has_reviewer CHECK (((translation_status <> 'human_approved'::text) OR (reviewed_at IS NOT NULL)))
);


--
-- Name: app_runtime_flags; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.app_runtime_flags (
    key text NOT NULL,
    value jsonb NOT NULL,
    updated_by uuid,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT app_runtime_flags_key_check CHECK ((key ~ '^[a-z][a-z0-9_]{1,60}$'::text))
);


--
-- Name: audit_log; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.audit_log (
    id bigint NOT NULL,
    action text NOT NULL,
    entity_type text NOT NULL,
    entity_id uuid,
    actor_id uuid,
    details jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: audit_log_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.audit_log ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.audit_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: categories; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.categories (
    slug text NOT NULL,
    name text NOT NULL,
    description text,
    sort_order integer DEFAULT 0 NOT NULL,
    CONSTRAINT categories_slug_check CHECK ((slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'::text))
);


--
-- Name: discovered_items; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.discovered_items (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    source_id uuid NOT NULL,
    item_key text NOT NULL,
    url text NOT NULL,
    title text NOT NULL,
    published_on date,
    language text,
    content_hash text NOT NULL,
    previous_hash text,
    text_excerpt text,
    extracted jsonb DEFAULT '{}'::jsonb NOT NULL,
    category text,
    opportunity_kind text,
    open_status text DEFAULT 'unknown'::text NOT NULL,
    change text DEFAULT 'new'::text NOT NULL,
    status text DEFAULT 'candidate'::text NOT NULL,
    duplicate_of uuid,
    first_seen_at timestamp with time zone DEFAULT now() NOT NULL,
    last_seen_at timestamp with time zone DEFAULT now() NOT NULL,
    last_changed_at timestamp with time zone DEFAULT now() NOT NULL,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    review_note text,
    imported_source_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT discovered_items_change_check CHECK ((change = ANY (ARRAY['new'::text, 'updated'::text, 'unchanged'::text]))),
    CONSTRAINT discovered_items_extracted_check CHECK ((length((extracted)::text) <= 20000)),
    CONSTRAINT discovered_items_item_key_check CHECK ((length(item_key) <= 1200)),
    CONSTRAINT discovered_items_open_status_check CHECK ((open_status = ANY (ARRAY['open'::text, 'closed'::text, 'unknown'::text]))),
    CONSTRAINT discovered_items_opportunity_kind_check CHECK ((opportunity_kind = ANY (ARRAY['scholarship'::text, 'competition'::text, 'program'::text, 'job'::text, 'event'::text]))),
    CONSTRAINT discovered_items_review_note_check CHECK ((length(review_note) <= 1000)),
    CONSTRAINT discovered_items_status_check CHECK ((status = ANY (ARRAY['candidate'::text, 'dismissed'::text, 'imported'::text]))),
    CONSTRAINT discovered_items_text_excerpt_check CHECK ((length(text_excerpt) <= 6000)),
    CONSTRAINT discovered_items_title_check CHECK ((length(title) <= 500)),
    CONSTRAINT discovered_items_url_check CHECK ((url ~ '^https?://'::text))
);


--
-- Name: discovery_sources; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.discovery_sources (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    agent_id text NOT NULL,
    name text NOT NULL,
    kind text NOT NULL,
    url text NOT NULL,
    config jsonb DEFAULT '{}'::jsonb NOT NULL,
    category text,
    language text DEFAULT 'ko'::text NOT NULL,
    enabled boolean DEFAULT true NOT NULL,
    last_checked_at timestamp with time zone,
    last_success_at timestamp with time zone,
    last_status text,
    last_error text,
    consecutive_failures integer DEFAULT 0 NOT NULL,
    last_listing_hash text,
    created_by uuid,
    updated_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT discovery_sources_agent_id_check CHECK ((agent_id = ANY (ARRAY['announcement'::text, 'scholarship'::text, 'career'::text, 'events'::text, 'immigration'::text, 'academic'::text, 'topik'::text]))),
    CONSTRAINT discovery_sources_config_check CHECK ((length((config)::text) <= 5000)),
    CONSTRAINT discovery_sources_kind_check CHECK ((kind = ANY (ARRAY['sch_board'::text, 'listing'::text, 'page'::text, 'saramin_api'::text, 'data_go_kr_jobs'::text, 'work24_api'::text]))),
    CONSTRAINT discovery_sources_language_check CHECK ((language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT discovery_sources_last_status_check CHECK ((last_status = ANY (ARRAY['ok'::text, 'partial'::text, 'failed'::text, 'blocked'::text]))),
    CONSTRAINT discovery_sources_name_check CHECK (((length(name) >= 2) AND (length(name) <= 200))),
    CONSTRAINT discovery_sources_url_check CHECK (((url ~ '^https?://'::text) AND (length(url) <= 1000)))
);


--
-- Name: document_chunks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.document_chunks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    version_id uuid NOT NULL,
    chunk_index integer NOT NULL,
    heading text,
    content text NOT NULL,
    content_hash text NOT NULL,
    token_count integer,
    page_start integer,
    page_end integer,
    chunk_strategy text DEFAULT 'v1'::text NOT NULL,
    embedding extensions.vector(384),
    embedding_model text,
    search_tsv tsvector GENERATED ALWAYS AS (to_tsvector('simple'::regconfig, ((COALESCE(heading, ''::text) || ' '::text) || content))) STORED,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT document_chunks_chunk_index_check CHECK ((chunk_index >= 0)),
    CONSTRAINT document_chunks_content_check CHECK ((length(btrim(content)) > 0)),
    CONSTRAINT embedding_has_model CHECK (((embedding IS NULL) OR (embedding_model IS NOT NULL)))
);


--
-- Name: document_suppressions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.document_suppressions (
    id bigint NOT NULL,
    source_id uuid NOT NULL,
    canonical_url text,
    external_id text,
    title text,
    reason text,
    suppressed_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT suppression_has_identity CHECK (((canonical_url IS NOT NULL) OR (external_id IS NOT NULL)))
);


--
-- Name: document_suppressions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.document_suppressions ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.document_suppressions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: document_translation_revisions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.document_translation_revisions (
    id bigint NOT NULL,
    translation_id uuid NOT NULL,
    title text,
    headings jsonb,
    body text,
    translation_status text NOT NULL,
    source_content_hash text,
    action text NOT NULL,
    note text,
    provider text,
    model text,
    actor_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: document_translation_revisions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.document_translation_revisions ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.document_translation_revisions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: document_translations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.document_translations (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    document_id uuid NOT NULL,
    version_id uuid NOT NULL,
    source_version_number integer NOT NULL,
    source_content_hash text NOT NULL,
    language_code text NOT NULL,
    title text DEFAULT ''::text NOT NULL,
    headings jsonb DEFAULT '[]'::jsonb NOT NULL,
    body text DEFAULT ''::text NOT NULL,
    translation_status text DEFAULT 'todo'::text NOT NULL,
    provider text,
    model text,
    generated_at timestamp with time zone,
    human_edited boolean DEFAULT false NOT NULL,
    warnings jsonb DEFAULT '[]'::jsonb NOT NULL,
    is_outdated boolean DEFAULT false NOT NULL,
    outdated_at timestamp with time zone,
    previous_translation_id uuid,
    review_note text,
    reviewed_by uuid,
    reviewed_at timestamp with time zone,
    original_verified boolean DEFAULT false NOT NULL,
    last_edited_by uuid,
    last_edited_at timestamp with time zone,
    submitted_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    scope text DEFAULT 'full'::text NOT NULL,
    CONSTRAINT document_translations_check CHECK (((translation_status = 'todo'::text) OR ((length(btrim(title)) > 0) AND (length(btrim(body)) > 0)))),
    CONSTRAINT document_translations_check1 CHECK (((translation_status <> 'human_approved'::text) OR ((reviewed_by IS NOT NULL) AND (reviewed_at IS NOT NULL) AND original_verified))),
    CONSTRAINT document_translations_language_code_check CHECK ((language_code = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT document_translations_scope_check CHECK ((scope = ANY (ARRAY['full'::text, 'summary'::text]))),
    CONSTRAINT document_translations_translation_status_check CHECK ((translation_status = ANY (ARRAY['todo'::text, 'machine_draft'::text, 'needs_review'::text, 'draft'::text, 'in_review'::text, 'changes_requested'::text, 'human_approved'::text, 'rejected'::text])))
);


--
-- Name: gpu_workers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.gpu_workers (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    status text DEFAULT 'active'::text NOT NULL,
    token_hash text NOT NULL,
    previous_token_hash text,
    previous_valid_until timestamp with time zone,
    expires_at timestamp with time zone NOT NULL,
    last_seen_at timestamp with time zone,
    created_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    rotated_at timestamp with time zone,
    revoked_at timestamp with time zone,
    CONSTRAINT gpu_workers_name_check CHECK ((name ~ '^[a-z0-9][a-z0-9-]{1,40}$'::text)),
    CONSTRAINT gpu_workers_previous_token_hash_check CHECK ((previous_token_hash ~ '^[0-9a-f]{64}$'::text)),
    CONSTRAINT gpu_workers_status_check CHECK ((status = ANY (ARRAY['active'::text, 'paused'::text, 'revoked'::text]))),
    CONSTRAINT gpu_workers_token_hash_check CHECK ((token_hash ~ '^[0-9a-f]{64}$'::text))
);


--
-- Name: ingestion_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ingestion_events (
    id bigint NOT NULL,
    job_id uuid NOT NULL,
    level text DEFAULT 'info'::text NOT NULL,
    step text NOT NULL,
    message text NOT NULL,
    data jsonb DEFAULT '{}'::jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT ingestion_events_level_check CHECK ((level = ANY (ARRAY['info'::text, 'warning'::text, 'error'::text])))
);


--
-- Name: ingestion_events_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.ingestion_events ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.ingestion_events_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: llm_daily_counters; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.llm_daily_counters (
    day date NOT NULL,
    key text NOT NULL,
    used integer DEFAULT 0 NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT llm_daily_counters_key_check CHECK ((key ~ '^[a-z][a-z0-9_:.-]{0,79}$'::text)),
    CONSTRAINT llm_daily_counters_used_check CHECK ((used >= 0))
);


--
-- Name: llm_usage_daily; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.llm_usage_daily (
    day date NOT NULL,
    lane text NOT NULL,
    provider text NOT NULL,
    model text NOT NULL,
    purpose text NOT NULL,
    attempts integer DEFAULT 0 NOT NULL,
    ok integer DEFAULT 0 NOT NULL,
    failed integer DEFAULT 0 NOT NULL,
    input_tokens bigint DEFAULT 0 NOT NULL,
    output_tokens bigint DEFAULT 0 NOT NULL,
    thinking_tokens bigint DEFAULT 0 NOT NULL,
    est_cost_usd numeric(14,6) DEFAULT 0 NOT NULL,
    priced boolean DEFAULT true NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT llm_usage_daily_attempts_check CHECK ((attempts >= 0)),
    CONSTRAINT llm_usage_daily_est_cost_usd_check CHECK ((est_cost_usd >= (0)::numeric)),
    CONSTRAINT llm_usage_daily_failed_check CHECK ((failed >= 0)),
    CONSTRAINT llm_usage_daily_input_tokens_check CHECK ((input_tokens >= 0)),
    CONSTRAINT llm_usage_daily_lane_check CHECK ((lane = ANY (ARRAY['chat'::text, 'background'::text]))),
    CONSTRAINT llm_usage_daily_model_check CHECK (((length(model) >= 1) AND (length(model) <= 120))),
    CONSTRAINT llm_usage_daily_ok_check CHECK ((ok >= 0)),
    CONSTRAINT llm_usage_daily_output_tokens_check CHECK ((output_tokens >= 0)),
    CONSTRAINT llm_usage_daily_provider_check CHECK (((length(provider) >= 1) AND (length(provider) <= 40))),
    CONSTRAINT llm_usage_daily_purpose_check CHECK (((length(purpose) >= 1) AND (length(purpose) <= 60))),
    CONSTRAINT llm_usage_daily_thinking_tokens_check CHECK ((thinking_tokens >= 0))
);


--
-- Name: notification_reads; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.notification_reads (
    user_id uuid NOT NULL,
    last_read_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.profiles (
    id uuid NOT NULL,
    email text,
    display_name text,
    preferred_language text DEFAULT 'en'::text NOT NULL,
    role text DEFAULT 'student'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    preferred_language_confirmed boolean DEFAULT false NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT profiles_preferred_language_check CHECK ((preferred_language = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text]))),
    CONSTRAINT profiles_role_check CHECK ((role = ANY (ARRAY['super_admin'::text, 'admin'::text, 'supporter'::text, 'student'::text])))
);


--
-- Name: searchable_chunks; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.searchable_chunks WITH (security_invoker='on') AS
 SELECT c.id AS chunk_id,
    c.version_id,
    c.chunk_index,
    c.heading,
    c.content,
    c.page_start,
    c.embedding,
    c.embedding_model,
    c.search_tsv,
    v.document_id,
    v.source_published_at,
    v.approved_at AS verified_at,
    d.title AS document_title,
    d.language AS document_language,
    d.canonical_url,
    s.id AS source_id,
    s.original_url,
    s.organization,
    s.authority_type,
    s.scope,
    s.category,
    v.valid_until,
    s.source_type,
    s.stale_after_days
   FROM (((public.document_chunks c
     JOIN public.document_versions v ON ((v.id = c.version_id)))
     JOIN public.source_documents d ON (((d.id = v.document_id) AND (d.current_version_id = v.id))))
     JOIN public.knowledge_sources s ON ((s.id = d.source_id)))
  WHERE ((v.verification_status = 'approved'::text) AND (NOT d.is_canceled) AND (d.archived_at IS NULL) AND s.is_active AND ((v.valid_from IS NULL) OR (v.valid_from <= now())) AND ((v.valid_until IS NULL) OR (v.valid_until > now())));


--
-- Name: support_agent_status; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.support_agent_status (
    supporter_id uuid NOT NULL,
    is_available boolean DEFAULT true NOT NULL,
    max_active_tickets integer DEFAULT 10 NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT support_agent_status_max_active_tickets_check CHECK (((max_active_tickets >= 1) AND (max_active_tickets <= 100)))
);


--
-- Name: support_ticket_assignments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.support_ticket_assignments (
    id bigint NOT NULL,
    ticket_id uuid NOT NULL,
    supporter_id uuid,
    assigned_by uuid,
    reason text,
    assigned_at timestamp with time zone DEFAULT now() NOT NULL,
    ended_at timestamp with time zone
);


--
-- Name: support_ticket_assignments_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.support_ticket_assignments ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.support_ticket_assignments_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: support_ticket_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.support_ticket_messages (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    ticket_id uuid NOT NULL,
    author_id uuid,
    author_role text NOT NULL,
    kind text DEFAULT 'message'::text NOT NULL,
    body text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT support_ticket_messages_author_role_check CHECK ((author_role = ANY (ARRAY['student'::text, 'supporter'::text, 'admin'::text, 'system'::text]))),
    CONSTRAINT support_ticket_messages_body_check CHECK (((length(btrim(body)) >= 1) AND (length(btrim(body)) <= 8000))),
    CONSTRAINT support_ticket_messages_kind_check CHECK ((kind = ANY (ARRAY['message'::text, 'info_request'::text, 'status'::text, 'system'::text])))
);


--
-- Name: support_tickets_ticket_number_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.support_tickets ALTER COLUMN ticket_number ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.support_tickets_ticket_number_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: supporter_languages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.supporter_languages (
    supporter_id uuid NOT NULL,
    language_code text NOT NULL,
    can_support boolean DEFAULT true NOT NULL,
    can_review_translations boolean DEFAULT false NOT NULL,
    is_team_lead boolean DEFAULT false NOT NULL,
    assigned_by uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT supporter_languages_language_code_check CHECK ((language_code = ANY (ARRAY['ko'::text, 'en'::text, 'id'::text, 'vi'::text, 'zh-CN'::text])))
);


--
-- Name: translation_revisions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.translation_revisions (
    id bigint NOT NULL,
    translation_id uuid NOT NULL,
    title text,
    body text,
    translation_status text NOT NULL,
    source_content_hash text,
    action text NOT NULL,
    note text,
    actor_id uuid,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: translation_revisions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.translation_revisions ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.translation_revisions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: user_notifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.user_notifications (
    id bigint NOT NULL,
    user_id uuid NOT NULL,
    kind text NOT NULL,
    title text NOT NULL,
    body text,
    entity_type text,
    entity_id uuid,
    link text,
    read_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT user_notifications_body_check CHECK (((body IS NULL) OR (length(body) <= 1000))),
    CONSTRAINT user_notifications_title_check CHECK ((length(title) <= 300))
);


--
-- Name: user_notifications_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.user_notifications ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.user_notifications_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: admin_notifications admin_notifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.admin_notifications
    ADD CONSTRAINT admin_notifications_pkey PRIMARY KEY (id);


--
-- Name: agent_controls agent_controls_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_controls
    ADD CONSTRAINT agent_controls_pkey PRIMARY KEY (agent_id);


--
-- Name: agent_schedules agent_schedules_agent_id_task_type_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_schedules
    ADD CONSTRAINT agent_schedules_agent_id_task_type_key UNIQUE (agent_id, task_type);


--
-- Name: agent_schedules agent_schedules_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_schedules
    ADD CONSTRAINT agent_schedules_pkey PRIMARY KEY (id);


--
-- Name: agent_task_events agent_task_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_task_events
    ADD CONSTRAINT agent_task_events_pkey PRIMARY KEY (id);


--
-- Name: agent_tasks agent_tasks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_tasks
    ADD CONSTRAINT agent_tasks_pkey PRIMARY KEY (id);


--
-- Name: ai_conversations ai_conversations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_conversations
    ADD CONSTRAINT ai_conversations_pkey PRIMARY KEY (id);


--
-- Name: ai_messages ai_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_messages
    ADD CONSTRAINT ai_messages_pkey PRIMARY KEY (id);


--
-- Name: allowed_source_domains allowed_source_domains_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.allowed_source_domains
    ADD CONSTRAINT allowed_source_domains_pkey PRIMARY KEY (domain);


--
-- Name: announcement_translations announcement_translations_announcement_id_language_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcement_translations
    ADD CONSTRAINT announcement_translations_announcement_id_language_code_key UNIQUE (announcement_id, language_code);


--
-- Name: announcement_translations announcement_translations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcement_translations
    ADD CONSTRAINT announcement_translations_pkey PRIMARY KEY (id);


--
-- Name: announcements announcements_document_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcements
    ADD CONSTRAINT announcements_document_id_key UNIQUE (document_id);


--
-- Name: announcements announcements_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcements
    ADD CONSTRAINT announcements_pkey PRIMARY KEY (id);


--
-- Name: app_runtime_flags app_runtime_flags_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.app_runtime_flags
    ADD CONSTRAINT app_runtime_flags_pkey PRIMARY KEY (key);


--
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (id);


--
-- Name: categories categories_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_pkey PRIMARY KEY (slug);


--
-- Name: discovered_items discovered_items_item_key_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovered_items
    ADD CONSTRAINT discovered_items_item_key_key UNIQUE (item_key);


--
-- Name: discovered_items discovered_items_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovered_items
    ADD CONSTRAINT discovered_items_pkey PRIMARY KEY (id);


--
-- Name: discovery_sources discovery_sources_agent_id_url_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_sources
    ADD CONSTRAINT discovery_sources_agent_id_url_key UNIQUE (agent_id, url);


--
-- Name: discovery_sources discovery_sources_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_sources
    ADD CONSTRAINT discovery_sources_pkey PRIMARY KEY (id);


--
-- Name: document_chunks document_chunks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_chunks
    ADD CONSTRAINT document_chunks_pkey PRIMARY KEY (id);


--
-- Name: document_chunks document_chunks_version_id_chunk_index_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_chunks
    ADD CONSTRAINT document_chunks_version_id_chunk_index_key UNIQUE (version_id, chunk_index);


--
-- Name: document_suppressions document_suppressions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_suppressions
    ADD CONSTRAINT document_suppressions_pkey PRIMARY KEY (id);


--
-- Name: document_translation_revisions document_translation_revisions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translation_revisions
    ADD CONSTRAINT document_translation_revisions_pkey PRIMARY KEY (id);


--
-- Name: document_translations document_translations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translations
    ADD CONSTRAINT document_translations_pkey PRIMARY KEY (id);


--
-- Name: document_translations document_translations_version_id_language_code_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translations
    ADD CONSTRAINT document_translations_version_id_language_code_key UNIQUE (version_id, language_code);


--
-- Name: document_versions document_versions_document_id_content_hash_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_document_id_content_hash_key UNIQUE (document_id, content_hash);


--
-- Name: document_versions document_versions_document_id_version_number_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_document_id_version_number_key UNIQUE (document_id, version_number);


--
-- Name: document_versions document_versions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_pkey PRIMARY KEY (id);


--
-- Name: gpu_workers gpu_workers_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gpu_workers
    ADD CONSTRAINT gpu_workers_name_key UNIQUE (name);


--
-- Name: gpu_workers gpu_workers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gpu_workers
    ADD CONSTRAINT gpu_workers_pkey PRIMARY KEY (id);


--
-- Name: ingestion_events ingestion_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ingestion_events
    ADD CONSTRAINT ingestion_events_pkey PRIMARY KEY (id);


--
-- Name: ingestion_jobs ingestion_jobs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ingestion_jobs
    ADD CONSTRAINT ingestion_jobs_pkey PRIMARY KEY (id);


--
-- Name: knowledge_sources knowledge_sources_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.knowledge_sources
    ADD CONSTRAINT knowledge_sources_pkey PRIMARY KEY (id);


--
-- Name: llm_daily_counters llm_daily_counters_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.llm_daily_counters
    ADD CONSTRAINT llm_daily_counters_pkey PRIMARY KEY (day, key);


--
-- Name: llm_usage_daily llm_usage_daily_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.llm_usage_daily
    ADD CONSTRAINT llm_usage_daily_pkey PRIMARY KEY (day, lane, provider, model, purpose);


--
-- Name: notification_reads notification_reads_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notification_reads
    ADD CONSTRAINT notification_reads_pkey PRIMARY KEY (user_id);


--
-- Name: profiles profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);


--
-- Name: source_documents source_documents_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.source_documents
    ADD CONSTRAINT source_documents_pkey PRIMARY KEY (id);


--
-- Name: support_agent_status support_agent_status_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_agent_status
    ADD CONSTRAINT support_agent_status_pkey PRIMARY KEY (supporter_id);


--
-- Name: support_ticket_assignments support_ticket_assignments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_ticket_assignments
    ADD CONSTRAINT support_ticket_assignments_pkey PRIMARY KEY (id);


--
-- Name: support_ticket_messages support_ticket_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_ticket_messages
    ADD CONSTRAINT support_ticket_messages_pkey PRIMARY KEY (id);


--
-- Name: support_tickets support_tickets_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_tickets
    ADD CONSTRAINT support_tickets_pkey PRIMARY KEY (id);


--
-- Name: support_tickets support_tickets_ticket_number_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_tickets
    ADD CONSTRAINT support_tickets_ticket_number_key UNIQUE (ticket_number);


--
-- Name: supporter_languages supporter_languages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supporter_languages
    ADD CONSTRAINT supporter_languages_pkey PRIMARY KEY (supporter_id, language_code);


--
-- Name: translation_revisions translation_revisions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.translation_revisions
    ADD CONSTRAINT translation_revisions_pkey PRIMARY KEY (id);


--
-- Name: user_notifications user_notifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_notifications
    ADD CONSTRAINT user_notifications_pkey PRIMARY KEY (id);


--
-- Name: admin_notifications_created_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX admin_notifications_created_idx ON public.admin_notifications USING btree (created_at DESC);


--
-- Name: agent_task_events_task_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX agent_task_events_task_idx ON public.agent_task_events USING btree (task_id, id);


--
-- Name: agent_tasks_active_dedupe_uidx; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX agent_tasks_active_dedupe_uidx ON public.agent_tasks USING btree (COALESCE((requested_by)::text, 'system'::text), idempotency_key) WHERE ((idempotency_key IS NOT NULL) AND (status = ANY (ARRAY['queued'::text, 'running'::text, 'awaiting_approval'::text])));


--
-- Name: agent_tasks_due_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX agent_tasks_due_idx ON public.agent_tasks USING btree (run_after) WHERE (status = 'queued'::text);


--
-- Name: agent_tasks_one_check_per_desk_uidx; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX agent_tasks_one_check_per_desk_uidx ON public.agent_tasks USING btree (agent_id) WHERE ((status = ANY (ARRAY['queued'::text, 'running'::text])) AND (task_type = ANY (ARRAY['announcement_discovery'::text, 'opportunity_discovery'::text, 'guidance_discovery'::text, 'event_discovery'::text])));


--
-- Name: agent_tasks_owner_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX agent_tasks_owner_idx ON public.agent_tasks USING btree (requested_by, created_at DESC);


--
-- Name: agent_tasks_parent_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX agent_tasks_parent_idx ON public.agent_tasks USING btree (parent_task_id);


--
-- Name: ai_conversations_user_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ai_conversations_user_idx ON public.ai_conversations USING btree (user_id, COALESCE(last_message_at, created_at) DESC);


--
-- Name: ai_messages_conv_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ai_messages_conv_idx ON public.ai_messages USING btree (conversation_id, created_at);


--
-- Name: announcement_translations_status_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX announcement_translations_status_idx ON public.announcement_translations USING btree (translation_status, language_code);


--
-- Name: announcements_category_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX announcements_category_idx ON public.announcements USING btree (category);


--
-- Name: announcements_created_by_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX announcements_created_by_idx ON public.announcements USING btree (created_by);


--
-- Name: announcements_deadline_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX announcements_deadline_idx ON public.announcements USING btree (deadline);


--
-- Name: announcements_status_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX announcements_status_idx ON public.announcements USING btree (publication_status);


--
-- Name: audit_log_created_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX audit_log_created_idx ON public.audit_log USING btree (created_at DESC);


--
-- Name: audit_log_entity_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX audit_log_entity_idx ON public.audit_log USING btree (entity_type, entity_id, created_at DESC);


--
-- Name: discovered_items_kind_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX discovered_items_kind_idx ON public.discovered_items USING btree (opportunity_kind, open_status) WHERE ((status <> 'dismissed'::text) AND (duplicate_of IS NULL));


--
-- Name: discovered_items_review_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX discovered_items_review_idx ON public.discovered_items USING btree (status, last_changed_at DESC);


--
-- Name: discovered_items_source_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX discovered_items_source_idx ON public.discovered_items USING btree (source_id, last_seen_at DESC);


--
-- Name: document_chunks_embedding_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_chunks_embedding_idx ON public.document_chunks USING hnsw (embedding extensions.vector_cosine_ops);


--
-- Name: document_chunks_trgm_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_chunks_trgm_idx ON public.document_chunks USING gin (content extensions.gin_trgm_ops);


--
-- Name: document_chunks_tsv_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_chunks_tsv_idx ON public.document_chunks USING gin (search_tsv);


--
-- Name: document_chunks_version_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_chunks_version_idx ON public.document_chunks USING btree (version_id);


--
-- Name: document_suppressions_ext_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX document_suppressions_ext_uniq ON public.document_suppressions USING btree (source_id, external_id) WHERE (external_id IS NOT NULL);


--
-- Name: document_suppressions_url_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX document_suppressions_url_uniq ON public.document_suppressions USING btree (source_id, canonical_url) WHERE (canonical_url IS NOT NULL);


--
-- Name: document_translation_revisions_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_translation_revisions_idx ON public.document_translation_revisions USING btree (translation_id, id DESC);


--
-- Name: document_translations_doc_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_translations_doc_idx ON public.document_translations USING btree (document_id, language_code);


--
-- Name: document_translations_status_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_translations_status_idx ON public.document_translations USING btree (language_code, translation_status) WHERE (NOT is_outdated);


--
-- Name: document_versions_file_sha_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_versions_file_sha_idx ON public.document_versions USING btree (((original_file ->> 'sha256'::text))) WHERE (original_file IS NOT NULL);


--
-- Name: document_versions_one_open_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX document_versions_one_open_uniq ON public.document_versions USING btree (document_id) WHERE (verification_status = ANY (ARRAY['draft'::text, 'pending_review'::text]));


--
-- Name: document_versions_status_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX document_versions_status_idx ON public.document_versions USING btree (verification_status);


--
-- Name: ingestion_events_job_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ingestion_events_job_idx ON public.ingestion_events USING btree (job_id, id);


--
-- Name: ingestion_jobs_active_file_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ingestion_jobs_active_file_uniq ON public.ingestion_jobs USING btree (((payload ->> 'sha256'::text))) WHERE ((job_type = 'ingest'::text) AND (status = ANY (ARRAY['queued'::text, 'running'::text])) AND (payload ? 'sha256'::text));


--
-- Name: ingestion_jobs_active_source_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ingestion_jobs_active_source_uniq ON public.ingestion_jobs USING btree (source_id) WHERE ((job_type = ANY (ARRAY['ingest'::text, 'board_sync'::text])) AND (status = ANY (ARRAY['queued'::text, 'running'::text])) AND (source_id IS NOT NULL));


--
-- Name: ingestion_jobs_gpu_queue_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ingestion_jobs_gpu_queue_idx ON public.ingestion_jobs USING btree (run_after, created_at) WHERE ((executor = 'gpu'::text) AND (status = 'queued'::text));


--
-- Name: ingestion_jobs_gpu_running_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ingestion_jobs_gpu_running_idx ON public.ingestion_jobs USING btree (lease_expires_at) WHERE ((executor = 'gpu'::text) AND (status = 'running'::text));


--
-- Name: ingestion_jobs_open_index_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ingestion_jobs_open_index_uniq ON public.ingestion_jobs USING btree (((payload ->> 'version_id'::text))) WHERE ((job_type = 'index_version'::text) AND (status = ANY (ARRAY['queued'::text, 'running'::text])));


--
-- Name: ingestion_jobs_queue_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ingestion_jobs_queue_idx ON public.ingestion_jobs USING btree (run_after, created_at) WHERE (status = 'queued'::text);


--
-- Name: ingestion_jobs_source_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ingestion_jobs_source_idx ON public.ingestion_jobs USING btree (source_id, created_at DESC);


--
-- Name: ingestion_jobs_status_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX ingestion_jobs_status_idx ON public.ingestion_jobs USING btree (status);


--
-- Name: ingestion_jobs_translation_open_uidx; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX ingestion_jobs_translation_open_uidx ON public.ingestion_jobs USING btree (((payload ->> 'translation_id'::text))) WHERE ((job_type = ANY (ARRAY['translate_document'::text, 'translate_announcement'::text])) AND (status = ANY (ARRAY['queued'::text, 'running'::text])));


--
-- Name: knowledge_sources_category_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX knowledge_sources_category_idx ON public.knowledge_sources USING btree (category);


--
-- Name: knowledge_sources_created_by_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX knowledge_sources_created_by_idx ON public.knowledge_sources USING btree (created_by);


--
-- Name: knowledge_sources_status_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX knowledge_sources_status_idx ON public.knowledge_sources USING btree (status);


--
-- Name: knowledge_sources_url_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX knowledge_sources_url_uniq ON public.knowledge_sources USING btree (source_type, original_url) WHERE ((source_type = ANY (ARRAY['website'::text, 'sch_board'::text])) AND (original_url IS NOT NULL));


--
-- Name: profiles_role_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX profiles_role_idx ON public.profiles USING btree (role);


--
-- Name: source_documents_ext_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX source_documents_ext_uniq ON public.source_documents USING btree (source_id, external_id) WHERE (external_id IS NOT NULL);


--
-- Name: source_documents_source_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX source_documents_source_idx ON public.source_documents USING btree (source_id);


--
-- Name: source_documents_url_uniq; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX source_documents_url_uniq ON public.source_documents USING btree (source_id, canonical_url) WHERE (canonical_url IS NOT NULL);


--
-- Name: support_ticket_assignments_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX support_ticket_assignments_idx ON public.support_ticket_assignments USING btree (ticket_id, assigned_at DESC);


--
-- Name: support_ticket_messages_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX support_ticket_messages_idx ON public.support_ticket_messages USING btree (ticket_id, created_at);


--
-- Name: support_tickets_assignee_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX support_tickets_assignee_idx ON public.support_tickets USING btree (assigned_to, status);


--
-- Name: support_tickets_queue_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX support_tickets_queue_idx ON public.support_tickets USING btree (language, status, created_at);


--
-- Name: support_tickets_student_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX support_tickets_student_idx ON public.support_tickets USING btree (student_id, created_at DESC);


--
-- Name: translation_revisions_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX translation_revisions_idx ON public.translation_revisions USING btree (translation_id, id DESC);


--
-- Name: user_notifications_user_idx; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX user_notifications_user_idx ON public.user_notifications USING btree (user_id, created_at DESC);


--
-- Name: agent_controls agent_controls_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER agent_controls_updated_at BEFORE UPDATE ON public.agent_controls FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: agent_schedules agent_schedules_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER agent_schedules_updated_at BEFORE UPDATE ON public.agent_schedules FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: agent_tasks agent_tasks_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER agent_tasks_updated_at BEFORE UPDATE ON public.agent_tasks FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: announcement_translations announcement_translations_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER announcement_translations_updated_at BEFORE UPDATE ON public.announcement_translations FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: announcements announcements_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER announcements_updated_at BEFORE UPDATE ON public.announcements FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: app_runtime_flags app_runtime_flags_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER app_runtime_flags_updated_at BEFORE UPDATE ON public.app_runtime_flags FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: audit_log audit_log_no_update; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER audit_log_no_update BEFORE DELETE OR UPDATE ON public.audit_log FOR EACH ROW EXECUTE FUNCTION public.audit_log_append_only();


--
-- Name: discovered_items discovered_items_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER discovered_items_updated_at BEFORE UPDATE ON public.discovered_items FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: discovery_sources discovery_sources_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER discovery_sources_updated_at BEFORE UPDATE ON public.discovery_sources FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: document_translations document_translations_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER document_translations_guard BEFORE INSERT OR UPDATE ON public.document_translations FOR EACH ROW EXECUTE FUNCTION public.guard_document_translation();


--
-- Name: document_translations document_translations_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER document_translations_updated_at BEFORE UPDATE ON public.document_translations FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: document_versions document_versions_delete_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER document_versions_delete_guard BEFORE DELETE ON public.document_versions FOR EACH ROW EXECUTE FUNCTION public.guard_version_delete();


--
-- Name: document_versions document_versions_immutable; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER document_versions_immutable BEFORE UPDATE ON public.document_versions FOR EACH ROW EXECUTE FUNCTION public.guard_version_immutability();


--
-- Name: knowledge_sources knowledge_sources_delete_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER knowledge_sources_delete_guard BEFORE DELETE ON public.knowledge_sources FOR EACH ROW EXECUTE FUNCTION public.guard_source_delete();


--
-- Name: knowledge_sources knowledge_sources_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER knowledge_sources_updated_at BEFORE UPDATE ON public.knowledge_sources FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: profiles profiles_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER profiles_guard BEFORE UPDATE ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.guard_profile_changes();


--
-- Name: source_documents source_documents_current_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER source_documents_current_guard BEFORE UPDATE ON public.source_documents FOR EACH ROW EXECUTE FUNCTION public.guard_current_version();


--
-- Name: source_documents source_documents_delete_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER source_documents_delete_guard BEFORE DELETE ON public.source_documents FOR EACH ROW EXECUTE FUNCTION public.guard_document_delete();


--
-- Name: source_documents source_documents_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER source_documents_updated_at BEFORE UPDATE ON public.source_documents FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();


--
-- Name: agent_controls agent_controls_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_controls
    ADD CONSTRAINT agent_controls_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: agent_schedules agent_schedules_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_schedules
    ADD CONSTRAINT agent_schedules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: agent_task_events agent_task_events_task_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_task_events
    ADD CONSTRAINT agent_task_events_task_id_fkey FOREIGN KEY (task_id) REFERENCES public.agent_tasks(id) ON DELETE CASCADE;


--
-- Name: agent_tasks agent_tasks_parent_task_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_tasks
    ADD CONSTRAINT agent_tasks_parent_task_id_fkey FOREIGN KEY (parent_task_id) REFERENCES public.agent_tasks(id) ON DELETE CASCADE;


--
-- Name: agent_tasks agent_tasks_requested_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.agent_tasks
    ADD CONSTRAINT agent_tasks_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: ai_conversations ai_conversations_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_conversations
    ADD CONSTRAINT ai_conversations_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: ai_messages ai_messages_conversation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ai_messages
    ADD CONSTRAINT ai_messages_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.ai_conversations(id) ON DELETE CASCADE;


--
-- Name: allowed_source_domains allowed_source_domains_added_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.allowed_source_domains
    ADD CONSTRAINT allowed_source_domains_added_by_fkey FOREIGN KEY (added_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: announcement_translations announcement_translations_announcement_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcement_translations
    ADD CONSTRAINT announcement_translations_announcement_id_fkey FOREIGN KEY (announcement_id) REFERENCES public.announcements(id) ON DELETE CASCADE;


--
-- Name: announcement_translations announcement_translations_last_edited_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcement_translations
    ADD CONSTRAINT announcement_translations_last_edited_by_fkey FOREIGN KEY (last_edited_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: announcement_translations announcement_translations_original_verified_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcement_translations
    ADD CONSTRAINT announcement_translations_original_verified_by_fkey FOREIGN KEY (original_verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: announcement_translations announcement_translations_reviewed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcement_translations
    ADD CONSTRAINT announcement_translations_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: announcements announcements_approved_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcements
    ADD CONSTRAINT announcements_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: announcements announcements_category_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcements
    ADD CONSTRAINT announcements_category_fkey FOREIGN KEY (category) REFERENCES public.categories(slug);


--
-- Name: announcements announcements_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcements
    ADD CONSTRAINT announcements_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: announcements announcements_document_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.announcements
    ADD CONSTRAINT announcements_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.source_documents(id) ON DELETE RESTRICT;


--
-- Name: app_runtime_flags app_runtime_flags_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.app_runtime_flags
    ADD CONSTRAINT app_runtime_flags_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: audit_log audit_log_actor_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: discovered_items discovered_items_duplicate_of_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovered_items
    ADD CONSTRAINT discovered_items_duplicate_of_fkey FOREIGN KEY (duplicate_of) REFERENCES public.discovered_items(id) ON DELETE SET NULL;


--
-- Name: discovered_items discovered_items_imported_source_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovered_items
    ADD CONSTRAINT discovered_items_imported_source_id_fkey FOREIGN KEY (imported_source_id) REFERENCES public.knowledge_sources(id) ON DELETE SET NULL;


--
-- Name: discovered_items discovered_items_reviewed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovered_items
    ADD CONSTRAINT discovered_items_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: discovered_items discovered_items_source_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovered_items
    ADD CONSTRAINT discovered_items_source_id_fkey FOREIGN KEY (source_id) REFERENCES public.discovery_sources(id) ON DELETE CASCADE;


--
-- Name: discovery_sources discovery_sources_category_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_sources
    ADD CONSTRAINT discovery_sources_category_fkey FOREIGN KEY (category) REFERENCES public.categories(slug);


--
-- Name: discovery_sources discovery_sources_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_sources
    ADD CONSTRAINT discovery_sources_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: discovery_sources discovery_sources_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discovery_sources
    ADD CONSTRAINT discovery_sources_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_chunks document_chunks_version_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_chunks
    ADD CONSTRAINT document_chunks_version_id_fkey FOREIGN KEY (version_id) REFERENCES public.document_versions(id) ON DELETE CASCADE;


--
-- Name: document_suppressions document_suppressions_source_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_suppressions
    ADD CONSTRAINT document_suppressions_source_id_fkey FOREIGN KEY (source_id) REFERENCES public.knowledge_sources(id) ON DELETE CASCADE;


--
-- Name: document_suppressions document_suppressions_suppressed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_suppressions
    ADD CONSTRAINT document_suppressions_suppressed_by_fkey FOREIGN KEY (suppressed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_translation_revisions document_translation_revisions_actor_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translation_revisions
    ADD CONSTRAINT document_translation_revisions_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_translation_revisions document_translation_revisions_translation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translation_revisions
    ADD CONSTRAINT document_translation_revisions_translation_id_fkey FOREIGN KEY (translation_id) REFERENCES public.document_translations(id) ON DELETE CASCADE;


--
-- Name: document_translations document_translations_document_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translations
    ADD CONSTRAINT document_translations_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.source_documents(id) ON DELETE CASCADE;


--
-- Name: document_translations document_translations_last_edited_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translations
    ADD CONSTRAINT document_translations_last_edited_by_fkey FOREIGN KEY (last_edited_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_translations document_translations_previous_translation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translations
    ADD CONSTRAINT document_translations_previous_translation_id_fkey FOREIGN KEY (previous_translation_id) REFERENCES public.document_translations(id) ON DELETE SET NULL;


--
-- Name: document_translations document_translations_reviewed_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translations
    ADD CONSTRAINT document_translations_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_translations document_translations_version_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_translations
    ADD CONSTRAINT document_translations_version_id_fkey FOREIGN KEY (version_id) REFERENCES public.document_versions(id) ON DELETE CASCADE;


--
-- Name: document_versions document_versions_activation_requested_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_activation_requested_by_fkey FOREIGN KEY (activation_requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_versions document_versions_approved_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_versions document_versions_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_versions document_versions_document_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.source_documents(id) ON DELETE CASCADE;


--
-- Name: document_versions document_versions_edited_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_edited_by_fkey FOREIGN KEY (edited_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: document_versions document_versions_rejected_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_rejected_by_fkey FOREIGN KEY (rejected_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: gpu_workers gpu_workers_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.gpu_workers
    ADD CONSTRAINT gpu_workers_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: ingestion_events ingestion_events_job_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ingestion_events
    ADD CONSTRAINT ingestion_events_job_id_fkey FOREIGN KEY (job_id) REFERENCES public.ingestion_jobs(id) ON DELETE CASCADE;


--
-- Name: ingestion_jobs ingestion_jobs_document_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ingestion_jobs
    ADD CONSTRAINT ingestion_jobs_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.source_documents(id) ON DELETE SET NULL;


--
-- Name: ingestion_jobs ingestion_jobs_requested_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ingestion_jobs
    ADD CONSTRAINT ingestion_jobs_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: ingestion_jobs ingestion_jobs_source_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ingestion_jobs
    ADD CONSTRAINT ingestion_jobs_source_id_fkey FOREIGN KEY (source_id) REFERENCES public.knowledge_sources(id) ON DELETE SET NULL;


--
-- Name: ingestion_jobs ingestion_jobs_version_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ingestion_jobs
    ADD CONSTRAINT ingestion_jobs_version_id_fkey FOREIGN KEY (version_id) REFERENCES public.document_versions(id) ON DELETE SET NULL;


--
-- Name: knowledge_sources knowledge_sources_archived_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.knowledge_sources
    ADD CONSTRAINT knowledge_sources_archived_by_fkey FOREIGN KEY (archived_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: knowledge_sources knowledge_sources_category_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.knowledge_sources
    ADD CONSTRAINT knowledge_sources_category_fkey FOREIGN KEY (category) REFERENCES public.categories(slug);


--
-- Name: knowledge_sources knowledge_sources_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.knowledge_sources
    ADD CONSTRAINT knowledge_sources_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: notification_reads notification_reads_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notification_reads
    ADD CONSTRAINT notification_reads_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: profiles profiles_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: source_documents source_documents_archived_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.source_documents
    ADD CONSTRAINT source_documents_archived_by_fkey FOREIGN KEY (archived_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: source_documents source_documents_canceled_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.source_documents
    ADD CONSTRAINT source_documents_canceled_by_fkey FOREIGN KEY (canceled_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: source_documents source_documents_current_version_fk; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.source_documents
    ADD CONSTRAINT source_documents_current_version_fk FOREIGN KEY (current_version_id) REFERENCES public.document_versions(id) ON DELETE SET NULL;


--
-- Name: source_documents source_documents_source_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.source_documents
    ADD CONSTRAINT source_documents_source_id_fkey FOREIGN KEY (source_id) REFERENCES public.knowledge_sources(id) ON DELETE CASCADE;


--
-- Name: support_agent_status support_agent_status_supporter_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_agent_status
    ADD CONSTRAINT support_agent_status_supporter_id_fkey FOREIGN KEY (supporter_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: support_ticket_assignments support_ticket_assignments_assigned_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_ticket_assignments
    ADD CONSTRAINT support_ticket_assignments_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: support_ticket_assignments support_ticket_assignments_supporter_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_ticket_assignments
    ADD CONSTRAINT support_ticket_assignments_supporter_id_fkey FOREIGN KEY (supporter_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: support_ticket_assignments support_ticket_assignments_ticket_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_ticket_assignments
    ADD CONSTRAINT support_ticket_assignments_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.support_tickets(id) ON DELETE CASCADE;


--
-- Name: support_ticket_messages support_ticket_messages_author_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_ticket_messages
    ADD CONSTRAINT support_ticket_messages_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: support_ticket_messages support_ticket_messages_ticket_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_ticket_messages
    ADD CONSTRAINT support_ticket_messages_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.support_tickets(id) ON DELETE CASCADE;


--
-- Name: support_tickets support_tickets_assigned_to_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_tickets
    ADD CONSTRAINT support_tickets_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: support_tickets support_tickets_source_conversation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_tickets
    ADD CONSTRAINT support_tickets_source_conversation_id_fkey FOREIGN KEY (source_conversation_id) REFERENCES public.ai_conversations(id) ON DELETE SET NULL;


--
-- Name: support_tickets support_tickets_student_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.support_tickets
    ADD CONSTRAINT support_tickets_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: supporter_languages supporter_languages_assigned_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supporter_languages
    ADD CONSTRAINT supporter_languages_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: supporter_languages supporter_languages_supporter_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.supporter_languages
    ADD CONSTRAINT supporter_languages_supporter_id_fkey FOREIGN KEY (supporter_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: translation_revisions translation_revisions_actor_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.translation_revisions
    ADD CONSTRAINT translation_revisions_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;


--
-- Name: translation_revisions translation_revisions_translation_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.translation_revisions
    ADD CONSTRAINT translation_revisions_translation_id_fkey FOREIGN KEY (translation_id) REFERENCES public.announcement_translations(id) ON DELETE CASCADE;


--
-- Name: user_notifications user_notifications_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.user_notifications
    ADD CONSTRAINT user_notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;


--
-- Name: admin_notifications; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.admin_notifications ENABLE ROW LEVEL SECURITY;

--
-- Name: admin_notifications admin_notifications_admin_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY admin_notifications_admin_read ON public.admin_notifications FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: agent_controls; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.agent_controls ENABLE ROW LEVEL SECURITY;

--
-- Name: agent_schedules; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.agent_schedules ENABLE ROW LEVEL SECURITY;

--
-- Name: agent_task_events; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.agent_task_events ENABLE ROW LEVEL SECURITY;

--
-- Name: agent_task_events agent_task_events_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY agent_task_events_own ON public.agent_task_events FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.agent_tasks t
  WHERE ((t.id = agent_task_events.task_id) AND (t.requested_by = auth.uid())))));


--
-- Name: agent_tasks; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.agent_tasks ENABLE ROW LEVEL SECURITY;

--
-- Name: agent_tasks agent_tasks_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY agent_tasks_own ON public.agent_tasks FOR SELECT TO authenticated USING ((requested_by = auth.uid()));


--
-- Name: ai_conversations; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ai_conversations ENABLE ROW LEVEL SECURITY;

--
-- Name: ai_conversations ai_conversations_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ai_conversations_own ON public.ai_conversations FOR SELECT TO authenticated USING ((user_id = auth.uid()));


--
-- Name: ai_messages; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ai_messages ENABLE ROW LEVEL SECURITY;

--
-- Name: ai_messages ai_messages_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ai_messages_own ON public.ai_messages FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.ai_conversations c
  WHERE ((c.id = ai_messages.conversation_id) AND (c.user_id = auth.uid())))));


--
-- Name: allowed_source_domains allowed_domains_admin_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY allowed_domains_admin_read ON public.allowed_source_domains FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: allowed_source_domains; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.allowed_source_domains ENABLE ROW LEVEL SECURITY;

--
-- Name: announcement_translations; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.announcement_translations ENABLE ROW LEVEL SECURITY;

--
-- Name: announcements; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.announcements ENABLE ROW LEVEL SECURITY;

--
-- Name: announcements announcements_admin_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY announcements_admin_all ON public.announcements TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: announcements announcements_public_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY announcements_public_read ON public.announcements FOR SELECT USING ((publication_status = 'published'::text));


--
-- Name: announcements announcements_supporter_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY announcements_supporter_insert ON public.announcements FOR INSERT TO authenticated WITH CHECK ((public.is_staff() AND (created_by = auth.uid()) AND (publication_status = 'draft'::text)));


--
-- Name: announcements announcements_supporter_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY announcements_supporter_own ON public.announcements FOR SELECT TO authenticated USING ((public.is_staff() AND (created_by = auth.uid())));


--
-- Name: app_runtime_flags; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.app_runtime_flags ENABLE ROW LEVEL SECURITY;

--
-- Name: audit_log audit_admin_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY audit_admin_read ON public.audit_log FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: audit_log; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;

--
-- Name: categories; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;

--
-- Name: categories categories_admin_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY categories_admin_write ON public.categories TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: categories categories_public_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY categories_public_read ON public.categories FOR SELECT USING (true);


--
-- Name: document_chunks chunks_admin_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY chunks_admin_read ON public.document_chunks FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: document_chunks chunks_supporter_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY chunks_supporter_own ON public.document_chunks FOR SELECT TO authenticated USING ((public.is_staff() AND (EXISTS ( SELECT 1
   FROM public.document_versions v
  WHERE ((v.id = document_chunks.version_id) AND (v.created_by = auth.uid()))))));


--
-- Name: discovered_items; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.discovered_items ENABLE ROW LEVEL SECURITY;

--
-- Name: discovery_sources; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.discovery_sources ENABLE ROW LEVEL SECURITY;

--
-- Name: document_chunks; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.document_chunks ENABLE ROW LEVEL SECURITY;

--
-- Name: document_suppressions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.document_suppressions ENABLE ROW LEVEL SECURITY;

--
-- Name: document_suppressions document_suppressions_admin_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY document_suppressions_admin_read ON public.document_suppressions FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: document_translation_revisions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.document_translation_revisions ENABLE ROW LEVEL SECURITY;

--
-- Name: document_translation_revisions document_translation_revisions_language_staff; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY document_translation_revisions_language_staff ON public.document_translation_revisions FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.document_translations t
  WHERE ((t.id = document_translation_revisions.translation_id) AND public.my_language_permission(t.language_code, 'any'::text)))));


--
-- Name: document_translations; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.document_translations ENABLE ROW LEVEL SECURITY;

--
-- Name: document_translations document_translations_language_staff_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY document_translations_language_staff_read ON public.document_translations FOR SELECT TO authenticated USING (public.my_language_permission(language_code, 'any'::text));


--
-- Name: document_translations document_translations_public_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY document_translations_public_read ON public.document_translations FOR SELECT USING (((translation_status = 'human_approved'::text) AND (NOT is_outdated) AND (EXISTS ( SELECT 1
   FROM ((public.source_documents d
     JOIN public.document_versions v ON ((v.id = d.current_version_id)))
     JOIN public.knowledge_sources s ON ((s.id = d.source_id)))
  WHERE ((d.id = document_translations.document_id) AND (d.current_version_id = document_translations.version_id) AND (v.verification_status = 'approved'::text) AND (NOT d.is_canceled) AND (d.archived_at IS NULL) AND s.is_active AND (s.authority_type <> 'supporter_submitted'::text))))));


--
-- Name: document_versions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.document_versions ENABLE ROW LEVEL SECURITY;

--
-- Name: source_documents documents_admin_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY documents_admin_all ON public.source_documents TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: source_documents documents_public_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY documents_public_read ON public.source_documents FOR SELECT USING (((current_version_id IS NOT NULL) AND (NOT is_canceled) AND (EXISTS ( SELECT 1
   FROM public.knowledge_sources s
  WHERE ((s.id = source_documents.source_id) AND s.is_active AND (s.source_type <> 'kakao_message'::text) AND (s.authority_type <> 'supporter_submitted'::text))))));


--
-- Name: source_documents documents_supporter_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY documents_supporter_own ON public.source_documents FOR SELECT TO authenticated USING ((public.is_staff() AND (EXISTS ( SELECT 1
   FROM public.knowledge_sources s
  WHERE ((s.id = source_documents.source_id) AND (s.created_by = auth.uid()))))));


--
-- Name: gpu_workers; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.gpu_workers ENABLE ROW LEVEL SECURITY;

--
-- Name: ingestion_events; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ingestion_events ENABLE ROW LEVEL SECURITY;

--
-- Name: ingestion_events ingestion_events_admin_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ingestion_events_admin_read ON public.ingestion_events FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: ingestion_jobs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ingestion_jobs ENABLE ROW LEVEL SECURITY;

--
-- Name: ingestion_jobs jobs_admin_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY jobs_admin_read ON public.ingestion_jobs FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: knowledge_sources; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.knowledge_sources ENABLE ROW LEVEL SECURITY;

--
-- Name: llm_daily_counters; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.llm_daily_counters ENABLE ROW LEVEL SECURITY;

--
-- Name: llm_usage_daily; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.llm_usage_daily ENABLE ROW LEVEL SECURITY;

--
-- Name: notification_reads; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.notification_reads ENABLE ROW LEVEL SECURITY;

--
-- Name: profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: profiles profiles_read_own_or_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profiles_read_own_or_admin ON public.profiles FOR SELECT TO authenticated USING (((id = auth.uid()) OR public.is_admin()));


--
-- Name: profiles profiles_update_by_super_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profiles_update_by_super_admin ON public.profiles FOR UPDATE TO authenticated USING (public.is_super_admin()) WITH CHECK (public.is_super_admin());


--
-- Name: profiles profiles_update_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY profiles_update_own ON public.profiles FOR UPDATE TO authenticated USING ((id = auth.uid())) WITH CHECK ((id = auth.uid()));


--
-- Name: source_documents; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.source_documents ENABLE ROW LEVEL SECURITY;

--
-- Name: knowledge_sources sources_admin_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY sources_admin_all ON public.knowledge_sources TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: knowledge_sources sources_public_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY sources_public_read ON public.knowledge_sources FOR SELECT USING ((is_active AND (source_type <> 'kakao_message'::text) AND (authority_type <> 'supporter_submitted'::text)));


--
-- Name: knowledge_sources sources_supporter_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY sources_supporter_own ON public.knowledge_sources FOR SELECT TO authenticated USING ((public.is_staff() AND (created_by = auth.uid())));


--
-- Name: support_agent_status; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.support_agent_status ENABLE ROW LEVEL SECURITY;

--
-- Name: support_agent_status support_agent_status_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY support_agent_status_read ON public.support_agent_status FOR SELECT TO authenticated USING (((supporter_id = auth.uid()) OR public.is_super_admin()));


--
-- Name: support_ticket_assignments support_assignments_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY support_assignments_read ON public.support_ticket_assignments FOR SELECT TO authenticated USING (((supporter_id = auth.uid()) OR (EXISTS ( SELECT 1
   FROM public.support_tickets t
  WHERE ((t.id = support_ticket_assignments.ticket_id) AND public.my_language_permission(t.language, 'lead'::text))))));


--
-- Name: support_ticket_assignments; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.support_ticket_assignments ENABLE ROW LEVEL SECURITY;

--
-- Name: support_ticket_messages; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.support_ticket_messages ENABLE ROW LEVEL SECURITY;

--
-- Name: support_ticket_messages support_ticket_messages_content; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY support_ticket_messages_content ON public.support_ticket_messages FOR SELECT TO authenticated USING (public.can_i_view_ticket(ticket_id));


--
-- Name: support_tickets; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.support_tickets ENABLE ROW LEVEL SECURITY;

--
-- Name: support_tickets support_tickets_content; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY support_tickets_content ON public.support_tickets FOR SELECT TO authenticated USING (public.can_i_view_ticket(id));


--
-- Name: supporter_languages; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.supporter_languages ENABLE ROW LEVEL SECURITY;

--
-- Name: supporter_languages supporter_languages_admin_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supporter_languages_admin_write ON public.supporter_languages TO authenticated USING (public.is_super_admin()) WITH CHECK (public.is_super_admin());


--
-- Name: supporter_languages supporter_languages_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY supporter_languages_read ON public.supporter_languages FOR SELECT TO authenticated USING (((supporter_id = auth.uid()) OR public.is_admin()));


--
-- Name: translation_revisions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.translation_revisions ENABLE ROW LEVEL SECURITY;

--
-- Name: translation_revisions translation_revisions_language_staff; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY translation_revisions_language_staff ON public.translation_revisions FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.announcement_translations t
  WHERE ((t.id = translation_revisions.translation_id) AND public.my_language_permission(t.language_code, 'any'::text)))));


--
-- Name: announcement_translations translations_admin_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY translations_admin_all ON public.announcement_translations TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: announcement_translations translations_language_staff_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY translations_language_staff_read ON public.announcement_translations FOR SELECT TO authenticated USING (public.my_language_permission(language_code, 'any'::text));


--
-- Name: announcement_translations translations_public_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY translations_public_read ON public.announcement_translations FOR SELECT USING (((translation_status = 'human_approved'::text) AND (NOT is_outdated) AND (EXISTS ( SELECT 1
   FROM public.announcements a
  WHERE ((a.id = announcement_translations.announcement_id) AND (a.publication_status = 'published'::text))))));


--
-- Name: announcement_translations translations_supporter_assigned; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY translations_supporter_assigned ON public.announcement_translations FOR SELECT TO authenticated USING ((public.is_staff() AND (EXISTS ( SELECT 1
   FROM public.supporter_languages sl
  WHERE ((sl.supporter_id = auth.uid()) AND (sl.language_code = announcement_translations.language_code))))));


--
-- Name: user_notifications; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.user_notifications ENABLE ROW LEVEL SECURITY;

--
-- Name: user_notifications user_notifications_mark_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY user_notifications_mark_read ON public.user_notifications FOR UPDATE TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));


--
-- Name: user_notifications user_notifications_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY user_notifications_own ON public.user_notifications FOR SELECT TO authenticated USING ((user_id = auth.uid()));


--
-- Name: document_versions versions_admin_all; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY versions_admin_all ON public.document_versions TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: document_versions versions_public_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY versions_public_read ON public.document_versions FOR SELECT USING (((verification_status = 'approved'::text) AND ((valid_from IS NULL) OR (valid_from <= now())) AND ((valid_until IS NULL) OR (valid_until > now())) AND (EXISTS ( SELECT 1
   FROM (public.source_documents d
     JOIN public.knowledge_sources s ON ((s.id = d.source_id)))
  WHERE ((d.id = document_versions.document_id) AND (d.current_version_id = document_versions.id) AND (NOT d.is_canceled) AND s.is_active AND (s.source_type <> 'kakao_message'::text) AND (s.authority_type <> 'supporter_submitted'::text))))));


--
-- Name: document_versions versions_supporter_own; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY versions_supporter_own ON public.document_versions FOR SELECT TO authenticated USING ((public.is_staff() AND (created_by = auth.uid())));


--
-- PostgreSQL database dump complete
--

\unrestrict dDZpmN6WXR82VUJO5xjMAxj2FwIMBJYiuf9qMfkm15S1hdeDrNBDhYNFEKxy30s

