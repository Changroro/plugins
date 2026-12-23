import hashlib
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
HANDOVER_ROOT = REPO_ROOT / "plugins" / "docs" / "skills" / "handover"
RESTART_ROOT = REPO_ROOT / "plugins" / "docs" / "skills" / "restart"
AUDIT = HANDOVER_ROOT / "scripts" / "audit.py"


class AuditTests(unittest.TestCase):
    def setUp(self):
        self.tempdir = tempfile.TemporaryDirectory()
        self.root = Path(self.tempdir.name)

    def tearDown(self):
        self.tempdir.cleanup()

    def write(self, relative, content):
        target = self.root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")

    def init_git(self):
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)

    def reviewable_lines(self, relative):
        lines = (self.root / relative).read_text(encoding="utf-8").splitlines()
        result = []
        in_fence = False
        for line_number, line in enumerate(lines, 1):
            if line.strip().startswith("```"):
                in_fence = not in_fence
                continue
            if in_fence or not line.strip():
                continue
            result.append({"line": line_number, "text": line.strip()})
        return result

    def write_semantic_review(self, agents_files):
        files = []
        for relative in agents_files:
            target = self.root / relative
            items = []
            for item in self.reviewable_lines(relative):
                items.append(
                    {
                        **item,
                        "memory_type": (
                            "structure"
                            if item["text"].startswith("#")
                            else "agent_policy"
                        ),
                        "kind": (
                            "heading" if item["text"].startswith("#") else "behavior"
                        ),
                        "decision": "accept",
                    }
                )
            files.append(
                {
                    "path": relative,
                    "sha256": hashlib.sha256(target.read_bytes()).hexdigest(),
                    "items": items,
                }
            )
        payload = {
            "schema": 1,
            "reviewer": "independent_subagent",
            "files": files,
        }
        self.write("semantic-review.json", json.dumps(payload))
        return "semantic-review.json"

    def run_audit(self, mode="routine", agents_files=None, review=True):
        command = [
            "python3",
            str(AUDIT),
            "--root",
            str(self.root),
            "--mode",
            mode,
            "--json",
        ]
        for agents_file in agents_files or []:
            command.extend(["--agents-file", agents_file])
        reviewed = []
        if mode == "full":
            reviewed = sorted(
                target.relative_to(self.root).as_posix()
                for target in self.root.rglob("AGENTS*.md")
                if target.name in {"AGENTS.md", "AGENTS.override.md"}
            )
        elif agents_files:
            reviewed = list(agents_files)
        if review is True and reviewed:
            review = self.write_semantic_review(reviewed)
        if isinstance(review, str):
            command.extend(["--review-file", review])
        result = subprocess.run(
            command,
            text=True,
            capture_output=True,
            check=False,
        )
        return result.returncode, json.loads(result.stdout)

    def write_valid_memory(self, agents="## Rules\n\n- Keep the project convention."):
        self.write("AGENTS.md", agents + "\n")
        self.write("CLAUDE.md", "@AGENTS.md\n")
        self.write(
            "HANDOFF.md",
            "# HANDOFF — Demo\n\n"
            "## Just done\n\n"
            "- Refined the memory policy.\n\n"
            "## Next up\n\n"
            "- Validate the policy against fixtures.\n",
        )
        self.write(".gitignore", "AGENTS.md\nCLAUDE.md\nHANDOFF.md\n")

    def violation_ids(self, payload):
        return {item["id"] for item in payload["violations"]}

    def test_line_count_is_not_a_policy(self):
        rules = "## Rules\n\n" + "\n".join(
            f"- Required project behavior {index}." for index in range(120)
        )
        self.write_valid_memory(rules)

        code, payload = self.run_audit("full")

        self.assertEqual(0, code, payload)
        self.assertNotIn("budget-agents", self.violation_ids(payload))

    def test_compatibility_versions_are_allowed_in_agents(self):
        self.write_valid_memory(
            "## Constraints\n\n- The project must remain compatible with Python 3.9."
        )

        code, payload = self.run_audit("full")

        self.assertEqual(0, code, payload)

    def test_tracked_memory_is_repository_owned(self):
        self.init_git()
        self.write_valid_memory()
        self.write(".gitignore", "")
        subprocess.run(
            ["git", "add", "AGENTS.md", "CLAUDE.md", "HANDOFF.md"],
            cwd=self.root,
            check=True,
        )

        code, payload = self.run_audit("full")

        self.assertEqual(0, code, payload)
        self.assertNotIn("upstream-tracked", self.violation_ids(payload))

    def test_nested_memory_scope_is_audited(self):
        self.init_git()
        self.write(
            "services/api/AGENTS.md", "## Rules\n\n- Bind the API to port 3002.\n"
        )
        self.write("services/api/CLAUDE.md", "@AGENTS.md\n")
        self.write(
            ".gitignore",
            "services/api/AGENTS.md\nservices/api/CLAUDE.md\n",
        )

        code, payload = self.run_audit("full")

        self.assertEqual(0, code, payload)
        self.assertEqual(1, payload["counts"]["agents"])
        self.assertEqual(1, payload["counts"]["scopes"])

    def test_agents_rejects_topical_knowledge_sections(self):
        self.write_valid_memory(
            "## Architecture\n\nThe API calls the worker.\n\n"
            "## Rules\n\n- Keep the project convention."
        )

        code, payload = self.run_audit("full")

        self.assertEqual(1, code)
        self.assertIn("agents-topical-section", self.violation_ids(payload))

    def test_agents_rejects_command_blocks(self):
        self.write_valid_memory(
            "## Rules\n\n- Keep the project convention.\n\n```sh\nnpm run dev\n```"
        )

        code, payload = self.run_audit("full")

        self.assertEqual(1, code)
        self.assertIn("agents-code-fence", self.violation_ids(payload))

    def test_full_mode_requires_independent_semantic_review(self):
        self.write_valid_memory()

        code, payload = self.run_audit("full", review=False)

        self.assertEqual(1, code)
        self.assertIn("agents-review-required", self.violation_ids(payload))

    def test_semantic_review_must_match_final_file_hash(self):
        self.write_valid_memory()
        review = self.write_semantic_review(["AGENTS.md"])
        self.write("AGENTS.md", "## Rules\n\n- A different rule.\n")

        code, payload = self.run_audit("full", review=review)

        self.assertEqual(1, code)
        self.assertIn("agents-review-hash", self.violation_ids(payload))

    def test_semantic_review_must_cover_every_content_line(self):
        self.write_valid_memory()
        review = self.write_semantic_review(["AGENTS.md"])
        target = self.root / review
        payload = json.loads(target.read_text(encoding="utf-8"))
        payload["files"][0]["items"] = []
        target.write_text(json.dumps(payload), encoding="utf-8")

        code, result = self.run_audit("full", review=review)

        self.assertEqual(1, code)
        self.assertIn("agents-review-coverage", self.violation_ids(result))

    def test_semantic_review_accepts_only_agent_policy(self):
        self.write_valid_memory()
        review = self.write_semantic_review(["AGENTS.md"])
        target = self.root / review
        payload = json.loads(target.read_text(encoding="utf-8"))
        payload["files"][0]["items"][0]["memory_type"] = "domain_spec"
        target.write_text(json.dumps(payload), encoding="utf-8")

        code, result = self.run_audit("full", review=review)

        self.assertEqual(1, code)
        self.assertIn("agents-review-decision", self.violation_ids(result))

    def test_routine_mode_does_not_reclassify_old_agents_content(self):
        self.write_valid_memory(
            "## Architecture\n\nThe API calls the worker.\n\n"
            "## Rules\n\n- Keep the project convention."
        )

        code, payload = self.run_audit("routine")

        self.assertEqual(0, code, payload)
        self.assertNotIn("agents-topical-section", self.violation_ids(payload))

    def test_routine_mode_audits_modified_agents_content(self):
        self.write_valid_memory(
            "## Architecture\n\nThe API calls the worker.\n\n"
            "## Rules\n\n- Keep the project convention."
        )

        code, payload = self.run_audit("routine", ["AGENTS.md"])

        self.assertEqual(1, code)
        self.assertIn("agents-topical-section", self.violation_ids(payload))

    def test_handoff_requires_the_selected_root(self):
        self.write("nested/HANDOFF.md", "## Just done\n\n- A different project.\n")
        for mode in ("routine", "resume"):
            with self.subTest(mode=mode):
                code, payload = self.run_audit(mode)
                self.assertEqual(1, code)
                self.assertIn("handoff-missing", self.violation_ids(payload))
                self.assertFalse((self.root / "HANDOFF.md").exists())

    def test_resume_checks_only_the_note_without_changing_the_workspace(self):
        self.init_git()
        self.write_valid_memory()
        self.write("CLAUDE.md", "Existing instructions without an import.")
        self.write("nested/HANDOFF.md", "Unrelated unfinished handoff.")
        self.write("draft.txt", "A user's edits.")
        before = {p: p.read_bytes() for p in self.root.rglob("*") if p.is_file()}

        code, payload = self.run_audit("resume")

        self.assertEqual(0, code, payload)
        self.assertEqual(1, payload["counts"]["handoffs"])
        self.assertEqual(0, payload["counts"]["agents"])
        self.assertEqual(
            before, {p: p.read_bytes() for p in self.root.rglob("*") if p.is_file()}
        )

    def test_completed_work_needs_no_invented_next_step(self):
        self.write(
            "HANDOFF.md",
            "## Just done\n\n- Verified the exported file with the user.\n",
        )
        for mode in ("routine", "resume", "full"):
            with self.subTest(mode=mode):
                code, payload = self.run_audit(mode)
                self.assertEqual(0, code, payload)

    def test_interrupted_work_can_resume_without_claiming_completion(self):
        self.write(
            "HANDOFF.md",
            "## In progress\n\n- Export fails on an empty sheet. Reproduced locally.\n\n"
            "## Context\n\n- Preserve the user's draft changes.\n\n"
            "## Next up\n\n- Run the empty sheet test against the pending fix.\n",
        )
        for mode in ("routine", "resume"):
            code, payload = self.run_audit(mode)
            self.assertEqual(0, code, payload)

    def test_missing_or_empty_continuation_is_not_an_action(self):
        for note in (
            "## In progress\n- Reproduced the bug.\n",
            "## Just done\n- Prepared a patch.\n## Blockers\n- Awaiting review.\n",
            "## Just done\n- Verified a patch.\n## Next up\n",
        ):
            with self.subTest(note=note):
                self.write("HANDOFF.md", note)
                code, payload = self.run_audit()
                self.assertEqual(1, code)
                self.assertIn("handoff-next-up", self.violation_ids(payload))

    def test_conflicting_and_empty_sections_fail(self):
        for extra in (
            "## In progress\n- Started another task.\n",
            "## Context\n",
            "## Blockers\n",
        ):
            with self.subTest(extra=extra):
                self.write_valid_memory()
                with (self.root / "HANDOFF.md").open("a") as stream:
                    stream.write("\n" + extra)
                self.assertEqual(1, self.run_audit()[0])

    def test_local_evidence_links_detect_drift(self):
        self.write("docs/검증 결과.md", "Supporting evidence.")
        self.write(
            "HANDOFF.md",
            "## Just done\n\n- [근거](docs/검증%20결과.md#통과) and [same](<docs/검증 결과.md>).\n\n"
            "## Next up\n\n- Check [remote](https://example.invalid/item) and "
            "[section](#context). Ignore `[example](missing.md)`.\n",
        )
        code, payload = self.run_audit()
        self.assertEqual(0, code, payload)
        (self.root / "docs/검증 결과.md").rename(self.root / "docs/moved.md")
        for mode in ("routine", "resume"):
            code, payload = self.run_audit(mode)
            self.assertEqual(1, code)
            self.assertIn("handoff-link", self.violation_ids(payload))

    def test_handoff_does_not_read_outside_the_chosen_workspace(self):
        with tempfile.TemporaryDirectory() as temporary:
            outside = Path(temporary) / "HANDOFF.md"
            outside.write_text("## Just done\n- Confidential outside note.\n")
            target = self.root / "HANDOFF.md"
            target.symlink_to(outside)
            for mode in ("routine", "resume"):
                code, payload = self.run_audit(mode)
                self.assertEqual(1, code)
                self.assertNotIn("Confidential", json.dumps(payload))
            target.unlink()
            (self.root / "elsewhere").symlink_to(
                outside.parent, target_is_directory=True
            )
            self.write(
                "HANDOFF.md", "## Just done\n- [Evidence](elsewhere/HANDOFF.md)\n"
            )
            code, payload = self.run_audit()
            self.assertIn("handoff-link", self.violation_ids(payload))

    def test_korean_execution_scope_and_dated_evidence_are_not_live_state(self):
        self.write("docs/report-2026-09-01.md", "검증 결과")
        self.write(
            "HANDOFF.md",
            "## Just done\n\n- 현재 브랜치에서 [빌드](docs/report-2026-09-01.md)만 확인했다. "
            "실기기에서는 실행하지 않았다.\n",
        )
        code, payload = self.run_audit("resume")
        self.assertEqual(0, code, payload)
        self.write("HANDOFF.md", "## Just done\n\n- 현재 서버가 실행 중이다.\n")
        code, payload = self.run_audit("resume")
        self.assertIn("handoff-live-state", self.violation_ids(payload))

    def test_routine_checks_explicitly_changed_scopes(self):
        self.write_valid_memory()
        self.write("api/AGENTS.md", "## Rules\n\n- Read the local checklist first.\n")
        self.write("api/HANDOFF.md", "Old independent project note.")
        code, payload = self.run_audit(agents_files=["api/AGENTS.md"])
        self.assertEqual({"claude-import"}, self.violation_ids(payload))
        self.write("api/CLAUDE.md", "@AGENTS.md\n")
        code, payload = self.run_audit(agents_files=["api/AGENTS.md"], review=False)
        self.assertIn("agents-review-required", self.violation_ids(payload))
        code, payload = self.run_audit(agents_files=["api/AGENTS.md"])
        self.assertEqual(0, code, payload)
        self.assertEqual(1, payload["counts"]["handoffs"])

    def test_handoff_rejects_volatile_history(self):
        self.write_valid_memory()
        self.write(
            "HANDOFF.md",
            "# HANDOFF — Demo\n\n"
            "## Just done\n\n"
            "- On 2026-09-01 deployed commit f1c1285 with sha256:abcdef123456 and processed 42 items.\n\n"
            "## Next up\n\n"
            "- The dev server is currently running.\n",
        )

        code, payload = self.run_audit()

        self.assertEqual(1, code)
        self.assertIn("handoff-volatile", self.violation_ids(payload))
        self.assertIn("handoff-live-state", self.violation_ids(payload))

    def test_handoff_allows_current_product_behavior(self):
        self.write_valid_memory()
        self.write(
            "HANDOFF.md",
            "# HANDOFF — Demo\n\n"
            "## Just done\n\n"
            "- Export now reflects the currently filtered results.\n\n"
            "## Next up\n\n"
            "- Validate the export columns.\n",
        )

        code, payload = self.run_audit()

        self.assertEqual(0, code, payload)
        self.assertNotIn("handoff-live-state", self.violation_ids(payload))

    def test_handoff_allows_only_one_just_done_item(self):
        self.write_valid_memory()
        self.write(
            "HANDOFF.md",
            "# HANDOFF — Demo\n\n"
            "## Just done\n\n"
            "- Updated the policy.\n"
            "- Updated the templates.\n\n"
            "## Next up\n\n"
            "- Validate fixtures.\n",
        )

        code, payload = self.run_audit()

        self.assertEqual(1, code)
        self.assertIn("handoff-just-done-count", self.violation_ids(payload))

    def test_existing_claude_instructions_must_import_agents(self):
        self.write_valid_memory()
        self.write("CLAUDE.md", "# Claude instructions\n\nKeep responses concise.\n")

        code, payload = self.run_audit()

        self.assertEqual(1, code)
        self.assertIn("claude-import", self.violation_ids(payload))

    def test_existing_claude_instructions_can_keep_their_content(self):
        self.write_valid_memory()
        self.write(
            "CLAUDE.md",
            "@AGENTS.md\n\n# Claude instructions\n\nKeep responses concise.\n",
        )

        code, payload = self.run_audit()

        self.assertEqual(0, code, payload)

    def test_legacy_agents_local_is_rejected(self):
        self.write("AGENTS.local.md", "## Rules\n\n- Keep the project convention.\n")
        self.write("CLAUDE.local.md", "@AGENTS.local.md\n")
        self.write(".gitignore", "AGENTS.local.md\nCLAUDE.local.md\n")

        code, payload = self.run_audit()

        self.assertEqual(1, code)
        self.assertIn("legacy-agents-local", self.violation_ids(payload))

    def test_agents_override_is_the_effective_scope_file(self):
        self.init_git()
        self.write_valid_memory()
        self.write("AGENTS.md", "## Rules\n\n- Use repository defaults.\n")
        self.write("AGENTS.override.md", "## Rules\n\n- Use local defaults.\n")
        self.write("CLAUDE.local.md", "@AGENTS.override.md\n")
        self.write(
            ".gitignore",
            "AGENTS.md\nAGENTS.override.md\nCLAUDE.md\nCLAUDE.local.md\nHANDOFF.md\n",
        )

        code, payload = self.run_audit("routine")

        self.assertEqual(0, code, payload)
        self.assertEqual(1, payload["counts"]["scopes"])

    def test_handoff_rejects_old_line_budget_markers(self):
        self.write_valid_memory()
        self.write(
            "HANDOFF.md",
            "# HANDOFF — Demo\n\n"
            "<!-- For the next session. ≤15 lines. -->\n\n"
            "## Just done\n\n"
            "- Refined the memory policy.\n\n"
            "## Next up\n\n"
            "- Validate the policy against fixtures.\n",
        )

        code, payload = self.run_audit("routine")

        self.assertEqual(1, code)
        self.assertIn("handoff-budget-marker", self.violation_ids(payload))

    def test_tracked_memory_must_not_be_ignored(self):
        self.init_git()
        self.write_valid_memory()
        subprocess.run(
            ["git", "add", "-f", "AGENTS.md", "CLAUDE.md", "HANDOFF.md"],
            cwd=self.root,
            check=True,
        )

        code, payload = self.run_audit()

        self.assertEqual(1, code)
        self.assertIn("gitignore-tracked", self.violation_ids(payload))


class DistributionTests(unittest.TestCase):
    def test_codex_adapters_point_to_canonical_skills(self):
        adapters = {
            "handover": HANDOVER_ROOT,
            "restart": RESTART_ROOT,
        }

        for name, canonical in adapters.items():
            adapter = REPO_ROOT / "plugins" / "docs" / "codex" / name
            self.assertTrue(adapter.is_symlink())
            self.assertEqual(canonical, Path(os.path.realpath(adapter)))

    def test_session_handover_is_removed(self):
        source = REPO_ROOT / "plugins" / "docs" / "skills" / "session-handover"
        adapter = REPO_ROOT / "plugins" / "docs" / "codex" / "session-handover"

        self.assertFalse(source.exists())
        self.assertFalse(source.is_symlink())
        self.assertFalse(adapter.exists())
        self.assertFalse(adapter.is_symlink())

    def test_restart_uses_portable_sibling_resources(self):
        restart = (RESTART_ROOT / "SKILL.md").read_text(encoding="utf-8")

        self.assertFalse((RESTART_ROOT / "scripts").exists())
        self.assertFalse((RESTART_ROOT / "scripts").is_symlink())
        self.assertFalse((RESTART_ROOT / "references").exists())
        self.assertFalse((RESTART_ROOT / "references").is_symlink())
        self.assertIn("../handover/scripts/audit.py", restart)
        self.assertIn("../handover/references/routing.md", restart)

    def test_handover_and_restart_contracts_are_separate(self):
        handover = (HANDOVER_ROOT / "SKILL.md").read_text(encoding="utf-8")
        restart = (RESTART_ROOT / "SKILL.md").read_text(encoding="utf-8")

        self.assertIn("name: handover", handover)
        self.assertIn("Update AGENTS", handover)
        self.assertNotIn("full memory audit", handover.lower())
        self.assertIn("name: restart", restart)
        self.assertIn("rebuild", restart.lower())
        self.assertIn("--mode full", restart)

    def test_user_communication_lists_only_changed_memory_files(self):
        for root in (HANDOVER_ROOT, RESTART_ROOT):
            skill = (root / "SKILL.md").read_text(encoding="utf-8")

            self.assertIn("추가:", skill)
            self.assertIn("수정:", skill)
            self.assertIn("followed only by memory-document paths", skill)
            self.assertIn("authorization or unresolved ambiguity", skill)

    def test_type_gate_precedes_admission_and_requires_a_critic(self):
        routing = (HANDOVER_ROOT / "references" / "routing.md").read_text(
            encoding="utf-8"
        )

        self.assertLess(
            routing.index("## Type gate"), routing.index("## Admission gate")
        )
        self.assertIn("Product and domain facts never become agent policy", routing)
        self.assertIn("independent critic", routing.lower())

    def test_semantic_review_contract_is_shared(self):
        review = HANDOVER_ROOT / "references" / "semantic-review.md"
        handover = (HANDOVER_ROOT / "SKILL.md").read_text(encoding="utf-8")
        restart = (RESTART_ROOT / "SKILL.md").read_text(encoding="utf-8")

        self.assertTrue(review.is_file())
        self.assertIn("--review-file", handover)
        self.assertIn("--review-file", restart)

    def test_docs_plugin_version_is_5_0_0(self):
        manifest = REPO_ROOT / "plugins" / "docs" / ".claude-plugin" / "plugin.json"
        payload = json.loads(manifest.read_text(encoding="utf-8"))

        self.assertEqual("5.0.0", payload["version"])


if __name__ == "__main__":
    unittest.main()
