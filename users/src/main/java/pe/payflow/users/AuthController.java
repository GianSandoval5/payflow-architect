package pe.payflow.users;

import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Duration;
import java.util.Base64;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpHeaders;
import org.springframework.http.ResponseCookie;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/auth")
public class AuthController {
    private static final SecureRandom RANDOM = new SecureRandom();
    private static final Duration TTL = Duration.ofHours(2);
    private final BCryptPasswordEncoder bcrypt = new BCryptPasswordEncoder(11);
    private final String dummyHash = bcrypt.encode(UUID.randomUUID().toString());
    private final JdbcTemplate db;
    private final boolean secure;

    public AuthController(JdbcTemplate db, @Value("${COOKIE_SECURE:false}") boolean secure) {
        this.db = db;
        this.secure = secure;
    }

    record Registration(String name, String handle, String password) {}
    record Login(String handle, String password) {}
    record Credential(UUID id, String hash) {}

    @GetMapping("/health")
    public Map<String,Boolean> health() {
        db.queryForObject("SELECT count(*) FROM credentials WHERE false", Long.class);
        return Map.of("ready", true);
    }

    @PostMapping("/register")
    @Transactional
    public ResponseEntity<?> register(@RequestBody Registration data) {
        String handle = normalize(data.handle);
        String name = data.name == null ? "" : data.name.strip();
        if (!handle.matches("[a-z][a-z0-9_]{2,23}") || handle.startsWith("demo_")
                || !name.matches("[\\p{L}][\\p{L}\\p{M} .'-]{1,59}")
                || !validPassword(data.password)) return problem(400, "INVALID_REGISTRATION");
        return create(handle, name, bcrypt.encode(data.password));
    }

    @ExceptionHandler(DuplicateKeyException.class)
    public ResponseEntity<?> duplicate() {
        return problem(409, "HANDLE_TAKEN");
    }

    @PostMapping("/demo")
    @Transactional
    public ResponseEntity<?> demo() {
        return create("demo_" + UUID.randomUUID().toString().replace("-", "").substring(0, 16),
                      "Gian Sandoval", null);
    }

    private ResponseEntity<?> create(String handle, String name, String hash) {
        UUID wallet = db.queryForObject("SELECT open_wallet(?,?,?)", UUID.class, handle, name, hash);
        return startSession(wallet, handle, 201);
    }

    @PostMapping("/login")
    @Transactional
    public ResponseEntity<?> login(@RequestBody Login data) {
        String handle = normalize(data.handle);
        if (!validPassword(data.password)) return problem(401, "LOGIN_FAILED");
        var credential = db.query("""
                SELECT wallet_id, password_hash FROM credentials c
                JOIN wallets w ON w.id=c.wallet_id WHERE w.handle=?
                """, (r,i) -> new Credential(r.getObject(1, UUID.class), r.getString(2)), handle)
                .stream().findFirst();
        boolean matches = bcrypt.matches(data.password, credential.map(Credential::hash).orElse(dummyHash));
        if (!matches || credential.isEmpty()) return problem(401, "LOGIN_FAILED");
        return startSession(credential.get().id, handle, 200);
    }

    private ResponseEntity<?> startSession(UUID wallet, String handle, int status) {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        String token = Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
        db.update("DELETE FROM sessions WHERE expires_at <= now()");
        db.update("""
                INSERT INTO sessions(token_hash,wallet_id,expires_at)
                VALUES (sha256(convert_to(?, 'UTF8')), ?, now() + ? * interval '1 second')
                """, token, wallet, TTL.toSeconds());
        return ResponseEntity.status(status).header(HttpHeaders.SET_COOKIE, cookie(token, TTL))
                .body(Map.of("handle", handle));
    }

    @PostMapping("/logout")
    public ResponseEntity<?> logout(@CookieValue(name="pf", defaultValue="") String token) {
        db.update("DELETE FROM sessions WHERE token_hash=sha256(convert_to(?, 'UTF8'))", token);
        return ResponseEntity.noContent().header(HttpHeaders.SET_COOKIE, cookie("", Duration.ZERO)).build();
    }

    private String cookie(String token, Duration ttl) {
        return ResponseCookie.from("pf", token).path("/api").maxAge(ttl).httpOnly(true)
                .sameSite("Strict").secure(secure).build().toString();
    }

    private static String normalize(String handle) {
        return handle == null ? "" : handle.strip().toLowerCase(Locale.ROOT);
    }

    private static boolean validPassword(String password) {
        return password != null && password.length() >= 10 && !password.isBlank()
                && password.indexOf(0) < 0 && password.getBytes(StandardCharsets.UTF_8).length <= 72;
    }

    private static ResponseEntity<?> problem(int status, String error) {
        return ResponseEntity.status(status).body(Map.of("error", error));
    }
}
