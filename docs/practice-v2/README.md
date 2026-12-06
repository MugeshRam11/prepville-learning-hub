# Practice V2 engineering and release report

**Hold release.** No hosted database changes, production promotion or UAT sign-off. All screenshots use local synthetic data. See the [30 acceptance scenarios](../../tests/PRACTICE_ACCEPTANCE_MATRIX.md).

## Source and deployment

The feature branch starts at readiness commit 66b956f328bfaf767cff0745dffb137c11dd2785. Both main at 7743e0be31b3bc048c841aa95c7ddcc24452f529 and the prior practice branch at 494716655c8f7eeb3b9c52b9bae3a1a722e25113 are ancestors. The latest successful [Vercel production deployment](https://prepville-learning-icwdha91u-mugeshs-projects-84d3bcba.vercel.app) in GitHub matches main, whose Practice page reads practice_sets. GitHub labels readiness as Preview. The custom-domain route, Hostinger configuration and Lovable source remain unverified. Lovable requested reauthentication.

After the security and staging gates, integrate readiness and the reviewed feature into the verified production branch, check the deployed SHA and domain binding, and smoke-test the real student and admin URLs. Changing the production branch now would serve an incompatible frontend.

## Changes

* 477f37a adds the catalogue, editors, paper selection, shared exam UI, account changes and Completed Tests.
* aa1e1b1 shares draft persistence and adds server-owned mock runs and stricter assessment policies.
* 3cab2c9 adds interactive preview, part keywords and regression checks. The pre-existing local deletion of the role consistency migration was left untouched. The clean checkout includes that tracked migration.

[Practice migration](../../supabase/migrations/20261206140122_practice_v2.sql) adds unit, keywords, part tags, protected editor configuration, hints, paper source and optional deadline. The catalogue uses server counts, stable ordering and indexed full-text search. Saving a parent indexes its part text and tags. Existing part text needs a reviewed backfill. The paper RPC selects unique parents, ranks owned scored history by unit and topic, and solves exact totals by retaining the best reachable count and subtotal for each mark group. It limits generation to 30 successful papers per owner per minute. Timed papers start at creation. Manual papers are untimed. Manual selections persist in owner-scoped tab storage and are revalidated. Extreme mark distributions still need load testing.

[Mock migration](../../supabase/migrations/20261206210135_shared_attempt_sync.sql) adds open_mock_run, save_mock_draft and finish_mock_run. It limits direct assessment writes to staff, restricts assessment reads, locks runs during writes and creates one pending evaluation per finalized run. Legacy direct-write callers and staff actions need staging compatibility tests. The profile questionnaire is optional. No consent is inferred. Confirmation, password policy, redirects and rate limits remain Auth dashboard settings.

[Question Bank](../../src/components/admin/QuestionBankManager.tsx) and [CSV import](../../src/components/admin/CSVImportModal.tsx) save individual parents. For multipart CSV repeat parent metadata and external_id, use part_label and part_text in display order and put the part marks and key on each row. Optional fields include unit, keywords, part_keywords, hint, answer_type, JSON editor_config and pipe-separated marking_rubric. import_practice_questions commits the whole batch or rejects it. Imported questions await review.

[Practice](../../src/pages/Practice.tsx) and the [paper builder](../../src/components/practice/PracticeSessionGeneratorModal.tsx) use the catalogue and generator. study_hints checks ownership and study mode. practice_review_v2 checks submission before returning official material. [Completed Tests](../../src/pages/CompletedTests.tsx) pages through the owner-filtered completed_assessments view. Mock results without a visible final evaluation show pending. Re-practising a paper revalidates its IDs against current publication.

## Mode evidence

[PracticeModeEditor](../../src/components/admin/PracticeModeEditor.tsx) uses Mock selector metadata and imports the original editors. The student projection excludes private mappings. [PracticeGrading](../../src/components/admin/PracticeGrading.tsx) and student review use EvaluationAnswerRenderer for configured modes. SQL tests cover storage and protected projections. Per-mode browser and accessibility sign-off remains open.

| Mode | Practice handling |
|---|---|
| Text/equation, short answer | Math input, validated numeric or polynomial comparison where supported |
| Working box | Text/math input and staff review |
| Single and multiple choice | Mock editor, protected correct IDs, server exact matching |
| Graph | Mock editor and player, expected geometry protected, staff review |
| Drag matching and ordering | Mock editors and players, protected mapping or sequence, staff review |
| Image drop and image fill | Mock editors and players, protected zone answers, staff review |
| Venn | Mock editor and player, protected region assignments, staff review |
| Smart math and table input | Hidden from new Practice authoring pending legacy verification |

## Shared exam code and remaining differences

[UnifiedMockExam](../../src/pages/UnifiedMockExam.tsx) and [PracticeSessionWorkspace](../../src/pages/PracticeSessionWorkspace.tsx) mount [ExamShell](../../src/components/unified-exam/ExamShell.tsx). Both use UnifiedExamHeader, QuestionNavigator, ExamSourcePanel, ExamQuestionCardsPanel, InteractiveAnswerBlock and ExamSecurity wrapping ExamLockdown. Both call [useAssessmentDrafts](../../src/hooks/useAssessmentDrafts.ts) for local recovery, serialized writes, reconnect retry and flushing before submission. Only acknowledged edits can follow the user to another device. Server deadlines reject late writes. Finalization still requires a client request.

Full engine parity remains open. Live ExamSyncProvider, staff pause, extensions, force-submit and secondary-tab handling remain Mock-specific. The two sources use different persistence RPCs and result routes. Verify staff controls against server deadlines before release. Concurrent device conflict resolution, suspicious-event persistence, immutable grade revision history, richer multi-year/difficulty filters, configurable review mix, historical metadata backfill and full keyboard coverage remain outstanding. Legacy mock configuration sanitization needs an independent audit.

## Verification

| Check | Observed result |
|---|---|
| npm ci | Succeeded. Audit reported 31 vulnerabilities including 13 high and 1 critical. Review dependency impact before release. |
| npm run build | Passed with chunk-size and Browserslist warnings |
| npx tsc --noEmit and npx tsc -p tsconfig.app.json --noEmit | Both passed |
| npm run lint | Zero errors, two unused disable warnings |
| npm test | 63 passed, zero failed or skipped in a clean checkout |
| Local Playwright practice configuration | One Chrome journey passed using an isolated PGlite adapter |
| Staging Playwright configuration | Exit 1 before tests. Synthetic staging account configuration missing and project inactive. |

The [local plan](catalogue-plan.txt) measured 102.583 ms for three filters plus two search terms, exact count and a 12-row page over 10,000 published parents. Fifty-question generation took 305.2 ms in the same run. These are single local measurements.

[Admin](v2-admin.png) · [Student](v2-student.png) · [320px layout](v2-mobile.png) · [Completed Tests](v2-completed.png)

## P0 containment and rollback

Read-only production inspection found legacy practice_sets, no question_bank or practice_sessions, eight unrestricted ALL policies and an authenticated self-write path on user_roles. One admin assignment exists. Its legitimacy is unverified. The live ledger returned 87 versions through 20260701161444. None matched the 112 numeric filename prefixes in the readiness tree. Reconcile by SQL contents, object definitions and actual data before recording any history repair. Never replay the directory blindly.

1. Freeze affected writes in a reviewed window. Preserve audit evidence, export roles and grants securely, verify every administrator independently and rotate exposed credentials. Remove broad write policies and role self-writes. Test anonymous, two unrelated students and verified staff.
2. Capture a restorable database backup and media inventory. Record counts, checksums, legacy-to-parent mappings and the current application SHA. Rehearse restoration on an isolated project.
3. Reconcile the baseline, then rehearse both linked migrations in order. Verify policies, advisors, Auth, media, historical attempts and all acceptance rows. The local suite rolls each new migration back inside a transaction and reapplies it. This does not prove post-cutover recovery.
4. If rehearsal fails, abort the transaction. After a committed cutover, stop writes, preserve the failed state and all subsequent attempts, restore the verified snapshot to an isolated target, reconcile new writes and media, reapply containment, verify ownership and counts, then switch application and database together. Never restore permissive policies or discard newer attempts.
5. Require independent security review, signed staging UAT and explicit release authorization before production changes.
