"""Black-box tests. Run only against a local PayFlow instance with sample funds."""
import concurrent.futures
import http.client
import json
import os
import threading
import unittest
import uuid

PORT = int(os.getenv("PAYFLOW_PORT", "8080"))


def request(path, cookie="", body=None, key=None, origin=None, expected=None):
    headers = {"Cookie": cookie, "Content-Type": "application/json"}
    if key:
        headers["Idempotency-Key"] = key
    if expected:
        headers["X-Wallet-Handle"] = expected
    if origin:
        headers["Origin"] = origin
    conn = http.client.HTTPConnection("127.0.0.1", PORT, timeout=20)
    try:
        conn.request("POST" if body is not None else "GET", "/api/" + path,
                     None if body is None else json.dumps(body), headers)
        response = conn.getresponse()
        return response.status, json.loads(response.read() or b'{}'), response.headers
    finally:
        conn.close()


def new_user():
    alias = "u" + uuid.uuid4().hex[:12]
    status, data, headers = request("auth/register", body={
        "name": "Usuario Prueba", "handle": alias, "password": "Payflow-Testing-1"})
    assert status == 201, (status, data)
    return alias, headers["Set-Cookie"].split(";")[0]


def send(cookie, alias, amount, key=None, note="Prueba"):
    return request("transfers", cookie, {"recipient": alias, "amountCents": amount, "note": note},
                   key or str(uuid.uuid4()))


def balance(cookie):
    return request("wallet", cookie)[1]["balanceCents"]


def race(n, operation):
    barrier = threading.Barrier(n, timeout=10)

    def simultaneous(index):
        barrier.wait()
        return operation(index)

    with concurrent.futures.ThreadPoolExecutor(max_workers=n) as pool:
        return list(pool.map(simultaneous, range(n)))


class Payments(unittest.TestCase):
    def test_login_logout_and_duplicate(self):
        alias, cookie = new_user()
        self.assertEqual(balance(cookie), 100000)
        self.assertEqual(request("auth/logout", cookie, {})[0], 204)
        self.assertEqual(request("wallet", cookie)[0], 401)
        user = {"handle": alias.upper(), "password": "Payflow-Testing-1"}
        self.assertEqual(request("auth/register", body={**user, "name": "Luis"})[0], 409)
        self.assertEqual(request("auth/login", body={**user, "password": "incorrecta!"})[0], 401)
        status, data, headers = request("auth/login", body=user)
        self.assertEqual((status, data["handle"]), (200, alias))
        self.assertIn("HttpOnly", headers["Set-Cookie"])
        self.assertIn("SameSite=Strict", headers["Set-Cookie"])
        self.assertNotEqual(cookie, headers["Set-Cookie"].split(";")[0])

    def test_access_controls_and_registration(self):
        self.assertEqual(request("auth/register", body={"name": "X", "handle": "X", "password": "x"})[0], 400)
        self.assertEqual(request("auth/demo", body={}, origin="https://example.org")[0], 403)
        self.assertEqual(request("wallet")[0], 401)
        self.assertEqual(request("contacts/diego")[0], 401)
        self.assertEqual(send("", "diego", 1)[0], 401)

    def test_demo(self):
        status, _, headers = request("auth/demo", body={})
        self.assertEqual(status, 201)
        cookie = headers["Set-Cookie"].split(";")[0]
        wallet = request("wallet", cookie)[1]
        self.assertEqual(wallet["balanceCents"], 122760)
        self.assertEqual(len(wallet["activity"]["items"]), 5)
        self.assertEqual(len(wallet["contacts"]), 4)
        self.assertEqual(request("contacts/diego", cookie)[1]["name"], "Diego Ríos")

    def test_validation_never_debits(self):
        alias, a = new_user()
        for bad in (0, -1, 1.25, "100", True, None, 100000001, 2**64):
            with self.subTest(amount=bad):
                self.assertEqual(send(a, "diego", bad)[0], 400)
        for target, expected in ((alias, 422), ("missing_xyz", 404), ("fondo", 404)):
            self.assertEqual(send(a, target, 100)[0], expected)
        body = {"recipient": "diego", "amountCents": 200}
        self.assertEqual(request("transfers", a, body)[0], 400)
        self.assertEqual(request("transfers", a, {**body, "sender": "mateo"}, str(uuid.uuid4()))[0], 400)
        self.assertEqual(send(a, "diego", 50, "invalid")[0], 400)
        self.assertEqual(send(a, "diego", 50, note="x" * 101)[0], 400)
        self.assertEqual(balance(a), 100000)

    def test_bilateral_receipt_and_conflict(self):
        alias, a = new_user()
        target, b = new_user()
        _, outsider = new_user()
        key = str(uuid.uuid4())
        status, first, _ = send(a, target, 5432, key)
        self.assertEqual(status, 201)
        retry, second, headers = send(a, target, 5432, key)
        self.assertEqual((retry, first), (200, second))
        self.assertEqual(headers["Idempotency-Replayed"], "true")
        self.assertEqual(send(a, target, 5433, key)[1]["error"], "KEY_CONFLICT")
        self.assertEqual(send(a, "diego", 5432, key)[0], 409)
        self.assertEqual(send(a, target, 5432, key, "Otra nota")[0], 409)
        for who in (a, b):
            self.assertEqual(request("transfers/" + first["id"], who)[1], first)
        self.assertEqual(request("transfers/" + first["id"], outsider)[0], 404)
        self.assertEqual((balance(a), balance(b)), (94568, 105432))
        self.assertEqual(send(b, alias, 1, key)[0], 201)

    def test_stale_browser_tab(self):
        old, _ = new_user()
        _, current = new_user()
        status, result, _ = request("transfers", current, {"recipient": "diego", "amountCents": 100},
                                    str(uuid.uuid4()), expected=old)
        self.assertEqual((status, result["error"]), (409, "ACCOUNT_CHANGED"))
        self.assertEqual(balance(current), 100000)

    def test_parallel_retries(self):
        _, sender = new_user()
        target, recipient = new_user()
        key = str(uuid.uuid4())
        results = race(24, lambda _: send(sender, target, 100000, key))
        self.assertCountEqual([r[0] for r in results], [201] + [200] * 23)
        self.assertEqual(len({r[1]["id"] for r in results}), 1)
        self.assertEqual((balance(sender), balance(recipient)), (0, 200000))

    def test_parallel_overspend(self):
        _, sender = new_user()
        target, recipient = new_user()
        results = race(24, lambda _: send(sender, target, 30000))
        self.assertCountEqual([r[0] for r in results], [201] * 3 + [409] * 21)
        self.assertTrue(all(body["error"] == "INSUFFICIENT_FUNDS" for status, body, _ in results if status == 409))
        self.assertEqual((balance(sender), balance(recipient)), (10000, 190000))

    def test_opposite_direction_and_pagination(self):
        left, a = new_user()
        right, b = new_user()
        results = race(32, lambda i: send(a, right, 200) if i % 2 else send(b, left, 200))
        self.assertEqual([r[0] for r in results], [201] * 32)
        self.assertEqual((balance(a), balance(b)), (100000, 100000))
        page = request("activity", a)[1]
        self.assertEqual(len(page["items"]), 20)
        older = request("activity?before=" + str(page["next"]), a)[1]
        self.assertIsNone(older["next"])
        self.assertEqual(len({r["id"] for r in page["items"] + older["items"]}), 33)
        self.assertEqual(request("activity?before=bad", a)[0], 400)


if __name__ == "__main__":
    unittest.main(verbosity=2)
