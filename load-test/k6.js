// k6 load test used to demonstrate Auto Scaling.
// Constant arrival rate (requests per second) so the request-count-per-
// target scaling policy has a predictable signal. Mostly reads, some writes.
import http from 'k6/http';
import { check } from 'k6';

const BASE_URL = __ENV.BASE_URL;
const RPS = Number(__ENV.RPS || 60);
const DURATION = __ENV.DURATION || '12m';

export const options = {
  scenarios: {
    steady_load: {
      executor: 'constant-arrival-rate',
      rate: RPS,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: 50,
      maxVUs: 300,
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    http_req_duration: ['p(95)<1000'],
  },
};

export default function () {
  if (Math.random() < 0.1) {
    const res = http.post(
      `${BASE_URL}/api/tasks`,
      JSON.stringify({ title: `load-test ${__VU}-${__ITER}` }),
      { headers: { 'Content-Type': 'application/json' }, tags: { name: 'create' } },
    );
    check(res, { 'create 201': (r) => r.status === 201 });
    return;
  }
  const res = http.get(`${BASE_URL}/api/tasks`, { tags: { name: 'list' } });
  check(res, { 'list 200': (r) => r.status === 200 });
}
