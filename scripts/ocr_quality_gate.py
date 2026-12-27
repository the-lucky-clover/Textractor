#!/usr/bin/env python3
"""Gate a declared image corpus; missing/unsupported cases are failures, never successes.

Measures Unicode code-point CER without whitespace/case normalization. Real OCR execution
is performed by RepresentativeOCRTests on macOS, not by this portable report tool.
"""
import argparse
import json
import math
from pathlib import Path

from benchmark_report import score

ROOT = Path(__file__).resolve().parents[1]


def evaluate(data, corpus, policy):
    if not isinstance(data, dict):
        raise ValueError('Measurements must be an object')
    if not isinstance(corpus, dict) or corpus.get('schema_version') != 1:
        raise ValueError('Corpus requires schema_version 1')
    if corpus.get('kind') != 'representative':
        raise ValueError('Synthetic fixtures cannot satisfy representative OCR signoff')
    environment = data.get('environment', {})
    if not isinstance(environment, dict) or any(not isinstance(environment.get(k), str) or not environment[k].strip()
                                               for k in ('hardware', 'os', 'corpus')):
        raise ValueError('Record hardware, OS and corpus identity')
    if not corpus.get('id') or environment['corpus'] != corpus['id']:
        raise ValueError('Measured corpus identity does not match')
    cases = corpus.get('cases')
    if not isinstance(cases, list) or not cases:
        raise ValueError('Corpus has no cases')
    by_id = {}
    images = set()
    for case in cases:
        if not isinstance(case, dict) or not isinstance(case.get('id'), str) or not case['id'].strip() or case['id'] in by_id:
            raise ValueError('Corpus case IDs must be nonempty and unique')
        if case.get('category') not in policy['categories'] or not isinstance(case.get('expected'), str):
            raise ValueError('Corpus needs a known category and verbatim expected text')
        if (case['category'] == 'blank') != (case['expected'] == ''):
            raise ValueError('Only blank cases may have empty expected text')
        if not isinstance(case.get('image'), str) or not case['image'].strip():
            raise ValueError('Corpus case requires an image path')
        image = Path(case['image'])
        if image.is_absolute() or '..' in image.parts or image.as_posix() in images:
            raise ValueError('Use unique relative image paths beneath the corpus directory')
        images.add(image.as_posix())
        if not isinstance(case.get('languages'), list) or any(not isinstance(x, str) or not x for x in case['languages']):
            raise ValueError('Each case declares languages; [] means Automatic')
        by_id[case['id']] = case
    samples = data.get('samples')
    if not isinstance(samples, list):
        raise ValueError('Measurements require a samples array')
    grouped = {key: [] for key in by_id}
    seen = set()
    for sample in samples:
        if not isinstance(sample, dict) or not isinstance(sample.get('case_id'), str) or sample['case_id'] not in by_id:
            raise ValueError('Unknown measured case')
        case = by_id[sample['case_id']]
        if type(sample.get('iteration')) is not int or sample['iteration'] < 1:
            raise ValueError('Iterations must be positive integers; exclude warm-up')
        key = (sample['case_id'], sample['iteration'])
        if key in seen:
            raise ValueError('Duplicate measured iteration')
        seen.add(key)
        if sample.get('expected') != case['expected'] or not isinstance(sample.get('actual'), str):
            raise ValueError('Ground truth mismatch or invalid OCR output')
        latency = sample.get('latency_ms')
        if type(latency) not in (int, float) or not math.isfinite(latency) or latency < 0:
            raise ValueError('Latency must be finite and nonnegative')
        if sample.get('status') != 'measured':
            raise ValueError('Skipped or unsupported cases cannot pass')
        if sample.get('languages') != case['languages']:
            raise ValueError('Recognition languages differ from corpus')
        grouped[case['id']].append(sample)
    failures, results = [], {}
    for category, limit in policy['categories'].items():
        selected = [c for c in cases if c['category'] == category]
        if len(selected) < limit['minimum_cases']:
            failures.append(f'{category}: insufficient distinct cases')
    for key, case in by_id.items():
        measured = grouped[key]
        if len(measured) < policy['minimum_iterations']:
            failures.append(f'{key}: insufficient measured iterations')
        if not measured:
            results[key] = {'status': 'missing'}
            continue
        limit = policy['categories'][case['category']]
        if case['category'] == 'blank':
            result = {'false_positive_count': sum(s['actual'] != '' for s in measured)}
            if result['false_positive_count']:
                failures.append(f'{key}: blank image produced text')
        else:
            result = score({'samples': measured})
            # A good run must not mask a bad iteration of the same image.
            worst = max(score({'samples': [s]})['character_error_rate'] for s in measured)
            result['worst_iteration_cer'] = worst
            if worst > limit['maximum_cer']:
                failures.append(f'{key}: character error rate exceeds {limit["maximum_cer"]}')
        ordered = sorted(s['latency_ms'] for s in measured)
        result['latency_p95_ms'] = ordered[math.ceil(.95 * len(ordered)) - 1]
        if result['latency_p95_ms'] > policy['maximum_p95_ms']:
            failures.append(f'{key}: p95 latency exceeds {policy["maximum_p95_ms"]} ms')
        results[key] = result
    return {'passed': not failures, 'failures': failures, 'cases': results,
            'environment': environment, 'policy': policy,
            'scope': 'OCR image-corpus measurements only; signed app acceptance is separate'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('measurements', type=Path)
    parser.add_argument('--corpus', required=True, type=Path)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    try:
        result = evaluate(json.loads(args.measurements.read_text()), json.loads(args.corpus.read_text()),
                          json.loads((ROOT / 'qa/ocr-policy.json').read_text()))
        content = json.dumps(result, indent=2, ensure_ascii=False, allow_nan=False) + '\n'
        if args.output:
            args.output.write_text(content)
        print(content, end='')
        return 0 if result['passed'] else 1
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f'OCR quality blocked: {error}\n')


if __name__ == '__main__':
    raise SystemExit(main())
