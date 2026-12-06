# Practice V2 acceptance matrix

Every row still requires hosted staging verification and sign-off. Local evidence uses synthetic accounts and an isolated PostgreSQL fixture in [the integration suite](practice-integration.test.mjs) and a [Chrome journey](../e2e/practice/workflows.spec.mjs) with an intercepted PostgREST transport. A local assertion does not establish the live grants, Auth configuration or device behavior.

| ID | Required outcome | Local evidence and outstanding checks |
|---|---|---|
| PB-01 | Standalone graph worth three marks | SQL persists private configuration and exposes canvas only. Exercise real editor and review. |
| PB-02 | One parent with one through four ordered parts | SQL creates all four sizes and checks mark reconciliation. |
| PB-03 | Independent Mock modes per part | Shared editor imports and mixed-mode storage. Verify every editor interaction. |
| PB-04 | Reject incomplete publication | Missing key, invalid graph and invalid totals tested. Expand malformed payload cases for every mode. |
| PB-05 | Archive without losing history | Archived prompt and revision identity checked. Verify private media after archive. |
| PB-06 | Unit and two keywords, count and pagination | Normalized search, part tags and bounded pages tested. |
| PB-07 | Exclude draft and out-of-scope content | Synthetic restricted rows and owner catalogue checks. |
| PB-08 | Exactly 13 distinct parents | Count and distinct IDs tested. Multipart prompts stay nested. |
| PB-09 | Exactly 15 questions and 30 marks or explicit failure | SQL verifies 15 distinct parents worth 30, rejects 31 and covers mixed sums. |
| PB-10 | Reject 50 from 40 | SQL verifies the explicit count of 40. |
| PB-11 | Manual selection across pages | Chrome selects 30. Duplicate IDs rejected in SQL. |
| PB-12 | Owned weak-topic ranking | Weighted part history selects an unseen question in the weak topic. No configurable spaced-review share yet. |
| PB-13 | Study hints and locked solutions | Owner hint, cross-owner denial and submission disclosure tested. |
| PB-14 | Timed exam without hints or keys | Shared shell, fullscreen, server deadline and late draft test. Verify multi-device, pause, extension and forced submission. |
| PB-15 | All modes save, reload and review | SQL projection checks and shared renderers. Full interaction matrix outstanding. |
| PB-16 | Ignore forged scores | Graph stays pending. Mock strips top-level forged marks. Direct score writes denied in fixture. |
| PB-17 | 2 + 0 + 4 gives 6/10 | Exact database assertion after staff partial credit. |
| PB-18 | Subjective work stays pending | Pending before review and weighted marks after review. |
| PB-19 | Repeat preserves attempts | Resume drafts and allocate fresh IDs after submission. |
| PB-20 | Both completed sources and owned reviews | Chrome shows both sources including a mock without an evaluation. Verify both deep links with real identities. |
| PB-21 | Deny another student | Two identities tested against drafts, runs, hints, reviews and results. |
| PB-22 | Deny anonymous authoring | Fixture denial and policy checks. Repeat every verb against live grants. |
| PB-23 | No self-promotion | Role insert denied locally. Production self-write policy remains a release blocker. |
| PB-24 | Idempotent generation and final grade | Sequential retries tested. Race simultaneous submits and lost responses on staging. |
| PB-25 | Disconnect and phone recovery | Chrome verifies acknowledged reload. Unsynced edits stay in the original browser. Cross-device tests outstanding. |
| PB-26 | Reversible legacy migration | Both migrations roll back and reapply in the fixture. Reconcile live IDs, media, policy history and backup restore. |
| PB-27 | 10,000 published parents, three filters and text | Local EXPLAIN ANALYZE with exact count and 12-row page. Measure hosted latency and mixed mark distributions. |
| PB-28 | Simple password accounts | Optional profile, server roles and confirmation-aware registration. Real Auth, reset, rate limits and second device outstanding. |
| PB-29 | Production safety | Blocked pending containment, independent roster verification, backup and rollback rehearsal. |
| PB-30 | 320px and keyboard | Mobile screenshot and Chrome flow. Complete keyboard, focus and screen-reader checks for all modes. |
