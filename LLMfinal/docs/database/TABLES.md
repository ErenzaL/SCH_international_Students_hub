# Tables (generated)

| Table | RLS | Policies | Indexes | Description |
|---|---|---|---|---|
| [`admin_notifications`](#admin_notifications) | yes | 1 | 2 |  |
| [`agent_controls`](#agent_controls) | yes | 0 | 1 |  |
| [`agent_schedules`](#agent_schedules) | yes | 0 | 2 |  |
| [`agent_task_events`](#agent_task_events) | yes | 1 | 2 |  |
| [`agent_tasks`](#agent_tasks) | yes | 1 | 6 |  |
| [`ai_conversations`](#ai_conversations) | yes | 1 | 2 |  |
| [`ai_messages`](#ai_messages) | yes | 1 | 2 |  |
| [`allowed_source_domains`](#allowed_source_domains) | yes | 1 | 1 |  |
| [`announcement_translations`](#announcement_translations) | yes | 4 | 3 |  |
| [`announcements`](#announcements) | yes | 4 | 6 |  |
| [`app_runtime_flags`](#app_runtime_flags) | yes | 0 | 1 |  |
| [`audit_log`](#audit_log) | yes | 1 | 3 |  |
| [`categories`](#categories) | yes | 2 | 1 |  |
| [`discovered_items`](#discovered_items) | yes | 0 | 5 |  |
| [`discovery_sources`](#discovery_sources) | yes | 0 | 2 |  |
| [`document_chunks`](#document_chunks) | yes | 2 | 6 |  |
| [`document_suppressions`](#document_suppressions) | yes | 1 | 3 |  |
| [`document_translation_revisions`](#document_translation_revisions) | yes | 1 | 2 |  |
| [`document_translations`](#document_translations) | yes | 2 | 4 |  |
| [`document_versions`](#document_versions) | yes | 3 | 6 |  |
| [`gpu_workers`](#gpu_workers) | yes | 0 | 2 |  |
| [`ingestion_events`](#ingestion_events) | yes | 1 | 2 |  |
| [`ingestion_jobs`](#ingestion_jobs) | yes | 1 | 10 |  |
| [`knowledge_sources`](#knowledge_sources) | yes | 3 | 5 |  |
| [`llm_daily_counters`](#llm_daily_counters) | yes | 0 | 1 |  |
| [`llm_usage_daily`](#llm_usage_daily) | yes | 0 | 1 |  |
| [`notification_reads`](#notification_reads) | yes | 0 | 1 |  |
| [`profiles`](#profiles) | yes | 3 | 2 |  |
| [`source_documents`](#source_documents) | yes | 3 | 4 |  |
| [`support_agent_status`](#support_agent_status) | yes | 1 | 1 |  |
| [`support_ticket_assignments`](#support_ticket_assignments) | yes | 1 | 2 |  |
| [`support_ticket_messages`](#support_ticket_messages) | yes | 1 | 2 |  |
| [`support_tickets`](#support_tickets) | yes | 1 | 5 |  |
| [`supporter_languages`](#supporter_languages) | yes | 2 | 1 |  |
| [`translation_revisions`](#translation_revisions) | yes | 1 | 2 |  |
| [`user_notifications`](#user_notifications) | yes | 2 | 2 |  |

## admin_notifications

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| kind | text | no |  |
| severity | text | no |  |
| title | text | no |  |
| message | text | yes |  |
| entity_type | text | yes |  |
| entity_id | uuid | yes |  |
| link | text | yes |  |
| created_at | timestamp_with_time_zone | no |  |

## agent_controls

| Column | Type | Null | Key |
|---|---|---|---|
| agent_id | text | no | PK |
| paused | boolean | no |  |
| note | text | yes |  |
| updated_by | uuid | yes | FK → profiles.id |
| updated_at | timestamp_with_time_zone | no |  |

## agent_schedules

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| agent_id | text | no |  |
| task_type | text | no |  |
| params | jsonb | no |  |
| enabled | boolean | no |  |
| interval_minutes | integer | no |  |
| state | jsonb | no |  |
| last_run_at | timestamp_with_time_zone | yes |  |
| last_success_at | timestamp_with_time_zone | yes |  |
| next_run_at | timestamp_with_time_zone | yes |  |
| last_error | text | yes |  |
| updated_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## agent_task_events

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| task_id | uuid | no | FK → agent_tasks.id |
| agent_id | text | no |  |
| step | text | no |  |
| tool | text | yes |  |
| message | text | no |  |
| data | jsonb | no |  |
| created_at | timestamp_with_time_zone | no |  |

## agent_tasks

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| agent_id | text | no |  |
| task_type | text | no |  |
| requested_by | uuid | yes | FK → profiles.id |
| parent_task_id | uuid | yes | FK → agent_tasks.id |
| depth | smallint | no |  |
| language | text | yes |  |
| params | jsonb | no |  |
| status | text | no |  |
| stage | text | yes |  |
| cancel_requested | boolean | no |  |
| idempotency_key | text | yes |  |
| output | jsonb | yes |  |
| citations | jsonb | no |  |
| error_code | text | yes |  |
| error_message | text | yes |  |
| attempts | integer | no |  |
| max_attempts | integer | no |  |
| run_after | timestamp_with_time_zone | no |  |
| heartbeat_at | timestamp_with_time_zone | yes |  |
| locked_by | text | yes |  |
| schedule_id | uuid | yes |  |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |
| started_at | timestamp_with_time_zone | yes |  |
| completed_at | timestamp_with_time_zone | yes |  |
| progress | jsonb | no |  |

## ai_conversations

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| user_id | uuid | no | FK → profiles.id |
| title | text | no |  |
| language | text | no |  |
| is_private | boolean | no |  |
| message_count | integer | no |  |
| last_message_at | timestamp_with_time_zone | yes |  |
| last_message_preview | text | yes |  |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## ai_messages

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| conversation_id | uuid | no | FK → ai_conversations.id |
| role | text | no |  |
| content | text | no |  |
| language | text | no |  |
| citations | jsonb | no |  |
| metadata | jsonb | no |  |
| created_at | timestamp_with_time_zone | no |  |

## allowed_source_domains

| Column | Type | Null | Key |
|---|---|---|---|
| domain | text | no | PK |
| note | text | yes |  |
| added_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |

## announcement_translations

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| announcement_id | uuid | no | FK → announcements.id |
| language_code | text | no |  |
| title | text | no |  |
| body | text | no |  |
| translation_status | text | no |  |
| reviewed_by | uuid | yes | FK → profiles.id |
| reviewed_at | timestamp_with_time_zone | yes |  |
| updated_at | timestamp_with_time_zone | no |  |
| source_content_hash | text | yes |  |
| is_outdated | boolean | no |  |
| review_note | text | yes |  |
| original_verified_by | uuid | yes | FK → profiles.id |
| original_verified_at | timestamp_with_time_zone | yes |  |
| last_edited_by | uuid | yes | FK → profiles.id |
| last_edited_at | timestamp_with_time_zone | yes |  |
| submitted_at | timestamp_with_time_zone | yes |  |
| created_at | timestamp_with_time_zone | no |  |
| provider | text | yes |  |
| model | text | yes |  |
| generated_at | timestamp_with_time_zone | yes |  |
| warnings | jsonb | no |  |

## announcements

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| document_id | uuid | no | FK → source_documents.id |
| title | text | no |  |
| category | text | no | FK → categories.slug |
| target_audience | text | yes |  |
| event_date | date | yes |  |
| deadline | date | yes |  |
| valid_from | date | yes |  |
| publication_status | text | no |  |
| original_language | text | no |  |
| source_type | text | no |  |
| evidence_note | text | yes |  |
| evidence_url | text | yes |  |
| is_test_data | boolean | no |  |
| created_by | uuid | yes | FK → profiles.id |
| submitted_at | timestamp_with_time_zone | yes |  |
| approved_by | uuid | yes | FK → profiles.id |
| approved_at | timestamp_with_time_zone | yes |  |
| rejection_reason | text | yes |  |
| canceled_at | timestamp_with_time_zone | yes |  |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## app_runtime_flags

| Column | Type | Null | Key |
|---|---|---|---|
| key | text | no | PK |
| value | jsonb | no |  |
| updated_by | uuid | yes | FK → profiles.id |
| updated_at | timestamp_with_time_zone | no |  |

## audit_log

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| action | text | no |  |
| entity_type | text | no |  |
| entity_id | uuid | yes |  |
| actor_id | uuid | yes | FK → profiles.id |
| details | jsonb | no |  |
| created_at | timestamp_with_time_zone | no |  |

## categories

| Column | Type | Null | Key |
|---|---|---|---|
| slug | text | no | PK |
| name | text | no |  |
| description | text | yes |  |
| sort_order | integer | no |  |

## discovered_items

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| source_id | uuid | no | FK → discovery_sources.id |
| item_key | text | no |  |
| url | text | no |  |
| title | text | no |  |
| published_on | date | yes |  |
| language | text | yes |  |
| content_hash | text | no |  |
| previous_hash | text | yes |  |
| text_excerpt | text | yes |  |
| extracted | jsonb | no |  |
| category | text | yes |  |
| opportunity_kind | text | yes |  |
| open_status | text | no |  |
| change | text | no |  |
| status | text | no |  |
| duplicate_of | uuid | yes | FK → discovered_items.id |
| first_seen_at | timestamp_with_time_zone | no |  |
| last_seen_at | timestamp_with_time_zone | no |  |
| last_changed_at | timestamp_with_time_zone | no |  |
| reviewed_by | uuid | yes | FK → profiles.id |
| reviewed_at | timestamp_with_time_zone | yes |  |
| review_note | text | yes |  |
| imported_source_id | uuid | yes | FK → knowledge_sources.id |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## discovery_sources

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| agent_id | text | no |  |
| name | text | no |  |
| kind | text | no |  |
| url | text | no |  |
| config | jsonb | no |  |
| category | text | yes | FK → categories.slug |
| language | text | no |  |
| enabled | boolean | no |  |
| last_checked_at | timestamp_with_time_zone | yes |  |
| last_success_at | timestamp_with_time_zone | yes |  |
| last_status | text | yes |  |
| last_error | text | yes |  |
| consecutive_failures | integer | no |  |
| last_listing_hash | text | yes |  |
| created_by | uuid | yes | FK → profiles.id |
| updated_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## document_chunks

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| version_id | uuid | no | FK → document_versions.id |
| chunk_index | integer | no |  |
| heading | text | yes |  |
| content | text | no |  |
| content_hash | text | no |  |
| token_count | integer | yes |  |
| page_start | integer | yes |  |
| page_end | integer | yes |  |
| chunk_strategy | text | no |  |
| embedding | vector | yes |  |
| embedding_model | text | yes |  |
| search_tsv | tsvector | yes |  |
| created_at | timestamp_with_time_zone | no |  |

## document_suppressions

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| source_id | uuid | no | FK → knowledge_sources.id |
| canonical_url | text | yes |  |
| external_id | text | yes |  |
| title | text | yes |  |
| reason | text | yes |  |
| suppressed_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |

## document_translation_revisions

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| translation_id | uuid | no | FK → document_translations.id |
| title | text | yes |  |
| headings | jsonb | yes |  |
| body | text | yes |  |
| translation_status | text | no |  |
| source_content_hash | text | yes |  |
| action | text | no |  |
| note | text | yes |  |
| provider | text | yes |  |
| model | text | yes |  |
| actor_id | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |

## document_translations

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| document_id | uuid | no | FK → source_documents.id |
| version_id | uuid | no | FK → document_versions.id |
| source_version_number | integer | no |  |
| source_content_hash | text | no |  |
| language_code | text | no |  |
| title | text | no |  |
| headings | jsonb | no |  |
| body | text | no |  |
| translation_status | text | no |  |
| provider | text | yes |  |
| model | text | yes |  |
| generated_at | timestamp_with_time_zone | yes |  |
| human_edited | boolean | no |  |
| warnings | jsonb | no |  |
| is_outdated | boolean | no |  |
| outdated_at | timestamp_with_time_zone | yes |  |
| previous_translation_id | uuid | yes | FK → document_translations.id |
| review_note | text | yes |  |
| reviewed_by | uuid | yes | FK → profiles.id |
| reviewed_at | timestamp_with_time_zone | yes |  |
| original_verified | boolean | no |  |
| last_edited_by | uuid | yes | FK → profiles.id |
| last_edited_at | timestamp_with_time_zone | yes |  |
| submitted_at | timestamp_with_time_zone | yes |  |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |
| scope | text | no |  |

## document_versions

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| document_id | uuid | no | FK → source_documents.id |
| version_number | integer | no |  |
| extracted_text | text | no |  |
| content_hash | text | no |  |
| source_published_at | timestamp_with_time_zone | yes |  |
| fetched_at | timestamp_with_time_zone | no |  |
| valid_from | timestamp_with_time_zone | yes |  |
| valid_until | timestamp_with_time_zone | yes |  |
| verification_status | text | no |  |
| was_approved | boolean | no |  |
| approved_by | uuid | yes | FK → profiles.id |
| approved_at | timestamp_with_time_zone | yes |  |
| rejected_by | uuid | yes | FK → profiles.id |
| rejected_at | timestamp_with_time_zone | yes |  |
| rejected_reason | text | yes |  |
| created_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |
| raw_text | text | yes |  |
| structured_data | jsonb | no |  |
| extraction_meta | jsonb | no |  |
| original_file | jsonb | yes |  |
| edited_by | uuid | yes | FK → profiles.id |
| edited_at | timestamp_with_time_zone | yes |  |
| review_note | text | yes |  |
| submitted_at | timestamp_with_time_zone | yes |  |
| indexing_status | text | no |  |
| indexed_at | timestamp_with_time_zone | yes |  |
| indexing_error | text | yes |  |
| activation_requested_by | uuid | yes | FK → profiles.id |
| activation_requested_at | timestamp_with_time_zone | yes |  |
| activation_note | text | yes |  |

## gpu_workers

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| name | text | no |  |
| status | text | no |  |
| token_hash | text | no |  |
| previous_token_hash | text | yes |  |
| previous_valid_until | timestamp_with_time_zone | yes |  |
| expires_at | timestamp_with_time_zone | no |  |
| last_seen_at | timestamp_with_time_zone | yes |  |
| created_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |
| rotated_at | timestamp_with_time_zone | yes |  |
| revoked_at | timestamp_with_time_zone | yes |  |

## ingestion_events

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| job_id | uuid | no | FK → ingestion_jobs.id |
| level | text | no |  |
| step | text | no |  |
| message | text | no |  |
| data | jsonb | no |  |
| created_at | timestamp_with_time_zone | no |  |

## ingestion_jobs

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| source_id | uuid | yes | FK → knowledge_sources.id |
| status | text | no |  |
| trigger | text | no |  |
| outcome | text | yes |  |
| document_id | uuid | yes | FK → source_documents.id |
| version_id | uuid | yes | FK → document_versions.id |
| payload | jsonb | no |  |
| error_code | text | yes |  |
| error_message | text | yes |  |
| statistics | jsonb | no |  |
| requested_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |
| started_at | timestamp_with_time_zone | yes |  |
| completed_at | timestamp_with_time_zone | yes |  |
| job_type | text | no |  |
| attempts | integer | no |  |
| max_attempts | integer | no |  |
| run_after | timestamp_with_time_zone | no |  |
| heartbeat_at | timestamp_with_time_zone | yes |  |
| locked_by | text | yes |  |
| source_title | text | yes |  |
| executor | text | no |  |
| lease_token | uuid | yes |  |
| lease_expires_at | timestamp_with_time_zone | yes |  |
| cancel_requested | boolean | no |  |

## knowledge_sources

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| title | text | no |  |
| original_url | text | yes |  |
| organization | text | no |  |
| source_type | text | no |  |
| authority_type | text | no |  |
| scope | text | no |  |
| category | text | no | FK → categories.slug |
| language | text | no |  |
| sync_frequency | text | no |  |
| is_active | boolean | no |  |
| status | text | no |  |
| is_test_data | boolean | no |  |
| last_ingestion_result | jsonb | yes |  |
| created_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |
| last_checked_at | timestamp_with_time_zone | yes |  |
| config | jsonb | no |  |
| stale_after_days | integer | yes |  |
| last_success_at | timestamp_with_time_zone | yes |  |
| last_change_at | timestamp_with_time_zone | yes |  |
| archived_at | timestamp_with_time_zone | yes |  |
| archived_by | uuid | yes | FK → profiles.id |
| archive_reason | text | yes |  |

## llm_daily_counters

| Column | Type | Null | Key |
|---|---|---|---|
| day | date | no | PK |
| key | text | no | PK |
| used | integer | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## llm_usage_daily

| Column | Type | Null | Key |
|---|---|---|---|
| day | date | no | PK |
| lane | text | no | PK |
| provider | text | no | PK |
| model | text | no | PK |
| purpose | text | no | PK |
| attempts | integer | no |  |
| ok | integer | no |  |
| failed | integer | no |  |
| input_tokens | bigint | no |  |
| output_tokens | bigint | no |  |
| thinking_tokens | bigint | no |  |
| est_cost_usd | numeric | no |  |
| priced | boolean | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## notification_reads

| Column | Type | Null | Key |
|---|---|---|---|
| user_id | uuid | no | PK FK → profiles.id |
| last_read_at | timestamp_with_time_zone | no |  |

## profiles

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| email | text | yes |  |
| display_name | text | yes |  |
| preferred_language | text | no |  |
| role | text | no |  |
| created_at | timestamp_with_time_zone | no |  |
| preferred_language_confirmed | boolean | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## source_documents

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| source_id | uuid | no | FK → knowledge_sources.id |
| canonical_url | text | yes |  |
| external_id | text | yes |  |
| title | text | no |  |
| language | text | no |  |
| document_type | text | no |  |
| current_version_id | uuid | yes | FK → document_versions.id |
| is_canceled | boolean | no |  |
| canceled_at | timestamp_with_time_zone | yes |  |
| canceled_reason | text | yes |  |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |
| metadata | jsonb | no |  |
| archived_at | timestamp_with_time_zone | yes |  |
| archived_by | uuid | yes | FK → profiles.id |
| archive_reason | text | yes |  |
| canceled_by | uuid | yes | FK → profiles.id |

## support_agent_status

| Column | Type | Null | Key |
|---|---|---|---|
| supporter_id | uuid | no | PK FK → profiles.id |
| is_available | boolean | no |  |
| max_active_tickets | integer | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## support_ticket_assignments

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| ticket_id | uuid | no | FK → support_tickets.id |
| supporter_id | uuid | yes | FK → profiles.id |
| assigned_by | uuid | yes | FK → profiles.id |
| reason | text | yes |  |
| assigned_at | timestamp_with_time_zone | no |  |
| ended_at | timestamp_with_time_zone | yes |  |

## support_ticket_messages

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| ticket_id | uuid | no | FK → support_tickets.id |
| author_id | uuid | yes | FK → profiles.id |
| author_role | text | no |  |
| kind | text | no |  |
| body | text | no |  |
| created_at | timestamp_with_time_zone | no |  |

## support_tickets

| Column | Type | Null | Key |
|---|---|---|---|
| id | uuid | no | PK |
| ticket_number | bigint | no |  |
| student_id | uuid | no | FK → profiles.id |
| language | text | no |  |
| subject | text | no |  |
| summary | text | no |  |
| priority | text | no |  |
| status | text | no |  |
| assigned_to | uuid | yes | FK → profiles.id |
| assigned_at | timestamp_with_time_zone | yes |  |
| accepted_at | timestamp_with_time_zone | yes |  |
| source_conversation_id | uuid | yes | FK → ai_conversations.id |
| shared_context | jsonb | no |  |
| consent_at | timestamp_with_time_zone | no |  |
| context_withdrawn_at | timestamp_with_time_zone | yes |  |
| escalated | boolean | no |  |
| escalation_reason | text | yes |  |
| escalated_at | timestamp_with_time_zone | yes |  |
| last_message_at | timestamp_with_time_zone | yes |  |
| last_student_message_at | timestamp_with_time_zone | yes |  |
| last_staff_message_at | timestamp_with_time_zone | yes |  |
| resolved_at | timestamp_with_time_zone | yes |  |
| satisfaction | smallint | yes |  |
| satisfaction_comment | text | yes |  |
| created_at | timestamp_with_time_zone | no |  |
| updated_at | timestamp_with_time_zone | no |  |

## supporter_languages

| Column | Type | Null | Key |
|---|---|---|---|
| supporter_id | uuid | no | PK FK → profiles.id |
| language_code | text | no | PK |
| can_support | boolean | no |  |
| can_review_translations | boolean | no |  |
| is_team_lead | boolean | no |  |
| assigned_by | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |

## translation_revisions

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| translation_id | uuid | no | FK → announcement_translations.id |
| title | text | yes |  |
| body | text | yes |  |
| translation_status | text | no |  |
| source_content_hash | text | yes |  |
| action | text | no |  |
| note | text | yes |  |
| actor_id | uuid | yes | FK → profiles.id |
| created_at | timestamp_with_time_zone | no |  |

## user_notifications

| Column | Type | Null | Key |
|---|---|---|---|
| id | bigint | no | PK |
| user_id | uuid | no | FK → profiles.id |
| kind | text | no |  |
| title | text | no |  |
| body | text | yes |  |
| entity_type | text | yes |  |
| entity_id | uuid | yes |  |
| link | text | yes |  |
| read_at | timestamp_with_time_zone | yes |  |
| created_at | timestamp_with_time_zone | no |  |
