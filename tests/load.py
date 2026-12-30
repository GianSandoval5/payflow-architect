"""Repeat 200 distinct operations five times against a local test wallet."""
import concurrent.futures
import statistics
import time
import uuid
from collections import Counter
from api import new_user, balance, send

if __name__ == "__main__":
    _, a = new_user()
    target, b = new_user()
    keys = [str(uuid.uuid4()) for _ in range(200)]

    def attempt(i):
        key = keys[i % len(keys)]
        start = time.perf_counter()
        status, data, _ = send(a, target, 100, key)
        return key, status, data.get("id"), (time.perf_counter() - start) * 1000

    with concurrent.futures.ThreadPoolExecutor(max_workers=20) as pool:
        results = list(pool.map(attempt, range(1000)))
    counts = Counter(status for _, status, _, _ in results)
    p95 = statistics.quantiles([ms for _, _, _, ms in results], n=100)[94]
    print(f"HTTP {dict(counts)}, p95 {p95:.1f} ms")
    assert counts == {201: 200, 200: 800}
    assert len({receipt for _, _, receipt, _ in results if receipt}) == 200
    assert len({(k, receipt) for k, _, receipt, _ in results}) == 200
    assert (balance(a), balance(b)) == (80000, 120000)
    print("OK 1000 requests, 200 posted, 800 replayed, balances PEN 800 and PEN 1200")
