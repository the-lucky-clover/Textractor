import copy
import unittest
from ocr_quality_gate import evaluate


class OCRQualityGateTests(unittest.TestCase):
    def setUp(self):
        self.policy = {'minimum_iterations': 2, 'maximum_p95_ms': 1500,
                       'categories': {'code': {'minimum_cases': 1, 'maximum_cer': .05},
                                      'blank': {'minimum_cases': 1}}}
        self.corpus = {'schema_version': 1, 'id': 'test-only', 'kind': 'representative', 'cases': [
            {'id': 'code', 'category': 'code', 'image': 'code.png', 'expected': 'x = 10;', 'languages': ['en-US']},
            {'id': 'blank', 'category': 'blank', 'image': 'blank.png', 'expected': '', 'languages': []}]}
        self.data = {'environment': {'hardware': 'unit-test-fixture', 'os': 'test', 'corpus': 'test-only'},
                     'samples': [dict(case_id=c['id'], iteration=i, expected=c['expected'], actual=c['expected'],
                                      languages=c['languages'], latency_ms=200, status='measured')
                                 for c in self.corpus['cases'] for i in (1, 2)]}

    def evaluate(self):
        return evaluate(self.data, self.corpus, self.policy)

    def test_complete_fixture_scores_without_claiming_signed_app(self):
        result = self.evaluate()
        self.assertTrue(result['passed'])
        self.assertIn('signed app acceptance is separate', result['scope'])

    def test_missing_case_or_iteration_blocks(self):
        for samples in ([], self.data['samples'][1:], self.data['samples'][:2]):
            data = copy.deepcopy(self.data)
            data['samples'] = samples
            self.assertFalse(evaluate(data, self.corpus, self.policy)['passed'])

    def test_missing_category_blocks(self):
        self.corpus['cases'].pop()
        self.data['samples'] = self.data['samples'][:2]
        self.assertFalse(self.evaluate()['passed'])

    def test_blank_false_positive_blocks(self):
        self.data['samples'][-1]['actual'] = 'invented text'
        self.assertFalse(self.evaluate()['passed'])

    def test_one_bad_iteration_cannot_hide_in_average(self):
        self.policy['categories']['code']['maximum_cer'] = .1
        self.data['samples'][0]['actual'] = 'x = 11;'
        self.assertFalse(self.evaluate()['passed'])

    def test_latency_boundary_and_outlier(self):
        self.data['samples'][0]['latency_ms'] = 1500
        self.assertTrue(self.evaluate()['passed'])
        self.data['samples'][0]['latency_ms'] = 1500.1
        self.assertFalse(self.evaluate()['passed'])

    def test_rejects_synthetic_corpus(self):
        self.corpus['kind'] = 'synthetic'
        with self.assertRaises(ValueError): self.evaluate()

    def test_invalid_samples_fail_closed(self):
        for key, value in [('iteration', 0), ('iteration', True), ('expected', 'different'),
                           ('actual', None), ('status', 'skipped'), ('case_id', 'unknown'),
                           ('latency_ms', float('nan')), ('latency_ms', float('inf')),
                           ('latency_ms', -1), ('latency_ms', True), ('languages', ['fr-FR'])]:
            data = copy.deepcopy(self.data)
            data['samples'][0][key] = value
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                evaluate(data, self.corpus, self.policy)

    def test_duplicate_samples_and_case_ids_fail(self):
        self.data['samples'].append(self.data['samples'][0])
        with self.assertRaises(ValueError): self.evaluate()
        self.data['samples'].pop()
        self.corpus['cases'].append(self.corpus['cases'][0])
        with self.assertRaises(ValueError): self.evaluate()

    def test_absent_or_mismatched_environment_fails(self):
        for env in ({}, {'hardware': 'x', 'os': 'test', 'corpus': 'wrong'}):
            self.data['environment'] = env
            with self.assertRaises(ValueError): self.evaluate()

    def test_code_whitespace_is_not_normalized_away(self):
        self.data['samples'][0]['actual'] = 'x=10;'
        self.assertFalse(self.evaluate()['passed'])

    def test_duplicate_or_external_image_paths_rejected(self):
        for image in ('code.png', './code.png', '../private.png', '/private.png'):
            corpus = copy.deepcopy(self.corpus)
            corpus['cases'][1]['image'] = image
            with self.subTest(image=image), self.assertRaises(ValueError):
                evaluate(self.data, corpus, self.policy)

    def test_measurements_must_be_an_object(self):
        for data in (None, [], 'text'):
            with self.assertRaises(ValueError): evaluate(data, self.corpus, self.policy)


if __name__ == '__main__':
    unittest.main()
