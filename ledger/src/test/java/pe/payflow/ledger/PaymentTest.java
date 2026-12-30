package pe.payflow.ledger;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;

class PaymentTest {
    private final String key = UUID.randomUUID().toString();
    private final ObjectNode body = new ObjectMapper().createObjectNode()
            .put("recipient", " Diego ").put("amountCents", 1);

    @Test void normalizesRecipientAndMemo() {
        Payment p = Payment.parse(body.put("note", "  Cena  "), key);
        assertEquals(new Payment("diego", 1, "Cena", UUID.fromString(key)), p);
    }

    @Test void acceptsUpperBoundOnly() {
        assertEquals(100_000_000, Payment.parse(body.put("amountCents",100_000_000), key).amountCents());
        assertThrows(IllegalArgumentException.class, () -> Payment.parse(body.put("amountCents",100_000_001), key));
    }

    @Test void refusesRoundingOrStringCoercion() {
        assertThrows(IllegalArgumentException.class, () -> Payment.parse(body.put("amountCents",2.1), key));
        assertThrows(IllegalArgumentException.class, () -> Payment.parse(body.put("amountCents","2"), key));
    }

    @Test void rejectsUntrustedSenderAndMissingKey() {
        assertThrows(IllegalArgumentException.class, () -> Payment.parse(body, null));
        assertThrows(IllegalArgumentException.class, () -> Payment.parse(body.put("sender","other"), key));
    }
}
