package pe.payflow.ledger;

import java.util.Locale;
import java.util.UUID;
import com.fasterxml.jackson.databind.JsonNode;

record Payment(String recipient, long amountCents, String note, UUID key) {
    static Payment parse(JsonNode body, String header) {
        if (body == null || !body.isObject() || !body.path("recipient").isTextual()
                || !body.path("amountCents").isIntegralNumber() || !body.path("amountCents").canConvertToLong()
                || (body.has("note") && !body.get("note").isTextual())
                || body.size() != (body.has("note") ? 3 : 2))
            throw new IllegalArgumentException("INVALID_PAYMENT");

        String target = body.get("recipient").asText().strip().toLowerCase(Locale.ROOT);
        long cents = body.get("amountCents").asLong();
        String note = body.path("note").asText("").strip();
        if (!target.matches("[a-z][a-z0-9_]{2,29}") || note.length() > 100
                || note.chars().anyMatch(Character::isISOControl))
            throw new IllegalArgumentException("INVALID_PAYMENT");
        if (cents < 1 || cents > 100_000_000L)
            throw new IllegalArgumentException("INVALID_AMOUNT");
        if (header == null || !header.matches("(?i)[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}"))
            throw new IllegalArgumentException("INVALID_KEY");
        return new Payment(target, cents, note, UUID.fromString(header));
    }
}
