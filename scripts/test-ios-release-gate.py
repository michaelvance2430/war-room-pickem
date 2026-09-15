import copy
import datetime as dt
import importlib.util
import json
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('gate', Path(__file__).with_name('verify-ios-release.py'))
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class ReleaseGateTests(unittest.TestCase):
    def setUp(self):
        self.contract = json.loads((gate.ROOT / 'native-ios/release-contract.json').read_text())
        self.now = dt.datetime.now(dt.timezone.utc)
        self.evidence = dict(project_id=self.contract['project_id'], verified_at=self.now.isoformat(),
                             source_sha256='tested-source', migrations=self.contract['migrations'],
                             checks={name: 'passed' for name in self.contract['checks']}, functions={})
        for name, dependency in self.contract['functions'].items():
            self.evidence['functions'][name] = dict(status='ACTIVE', verify_jwt=True,
                version=dependency['minimum_version'], source_sha256=gate.digest((gate.ROOT / dependency['source']).read_bytes()))

    def verify(self, evidence):
        gate.validate(self.contract, evidence, 'tested-source', self.now)

    def test_current_matching_evidence_passes(self):
        self.verify(self.evidence)

    def test_old_poll_deployment_is_rejected(self):
        self.evidence['functions']['cfb-polls']['version'] = 7
        with self.assertRaisesRegex(ValueError, 'old deployed version'):
            self.verify(self.evidence)

    def test_unshipped_source_is_rejected_even_with_new_version(self):
        self.evidence['functions']['cfb-polls']['source_sha256'] = 'old-code'
        with self.assertRaisesRegex(ValueError, 'deployed code differs'):
            self.verify(self.evidence)

    def test_missing_migration_is_rejected(self):
        self.evidence['migrations'] = ['build32_thirty_game_cards']
        with self.assertRaisesRegex(ValueError, 'migration missing'):
            self.verify(self.evidence)

    def test_stale_and_future_evidence_are_rejected(self):
        for hours in (-25, 1):
            evidence = copy.deepcopy(self.evidence)
            evidence['verified_at'] = (self.now + dt.timedelta(hours=hours)).isoformat()
            with self.assertRaisesRegex(ValueError, 'stale or future'):
                self.verify(evidence)

    def test_different_source_and_wrong_project_are_rejected(self):
        for field in ('source_sha256', 'project_id'):
            evidence = copy.deepcopy(self.evidence)
            evidence[field] = 'wrong'
            with self.assertRaises(ValueError):
                self.verify(evidence)

    def test_missing_acceptance_check_is_rejected(self):
        del self.evidence['checks']['native_tests']
        with self.assertRaisesRegex(ValueError, 'native_tests'):
            self.verify(self.evidence)

    def test_inactive_function_or_disabled_auth_is_rejected(self):
        for field, value in [('status', 'REMOVED'), ('verify_jwt', False)]:
            evidence = copy.deepcopy(self.evidence)
            evidence['functions']['cfb-polls'][field] = value
            with self.assertRaises(ValueError):
                self.verify(evidence)

    def test_review_cannot_skip_physical_recording_or_owner_resolution(self):
        receipt = {'build': self.contract['build'], 'source_sha256': 'tested-source'}
        review = dict(receipt, checks={name: 'passed' for name in self.contract['review_checks']})
        for name in self.contract['review_checks']:
            incomplete = copy.deepcopy(review)
            incomplete['checks'][name] = 'pending'
            with self.assertRaisesRegex(ValueError, name):
                gate.validate_review(self.contract, incomplete, receipt)

    def test_review_cannot_reuse_an_old_builds_recording_evidence(self):
        receipt = {'build': self.contract['build'], 'source_sha256': 'tested-source'}
        review = {'build': '32', 'source_sha256': 'old-source'}
        with self.assertRaisesRegex(ValueError, 'another build'):
            gate.validate_review(self.contract, review, receipt)


if __name__ == '__main__':
    unittest.main()
