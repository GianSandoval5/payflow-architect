package pe.payflow.ledger;

import java.sql.*;
import java.util.*;
import javax.sql.DataSource;
import jakarta.inject.Inject;
import jakarta.ws.rs.*;
import jakarta.ws.rs.core.*;
import com.fasterxml.jackson.databind.JsonNode;

@Path("/api")
@Produces(MediaType.APPLICATION_JSON)
public class LedgerResource {
    private static final int PAGE = 20;
    private static final String HISTORY = """
        SELECT j.seq,j.id,s.handle,s.name,r.handle,r.name,j.cents,j.note,j.posted_at
        FROM journal j JOIN wallets s ON s.id=j.sender JOIN wallets r ON r.id=j.recipient
        WHERE (j.sender=? OR j.recipient=?)
        """;
    @Inject DataSource database;

    public record Contact(String handle, String name) {}
    public record Receipt(long seq, UUID id, Contact sender, Contact recipient, long amountCents,
                          String note, String postedAt) {}
    public record Activity(List<Receipt> items, Long next) {}
    public record Wallet(Contact owner, long balanceCents, String currency, List<Contact> contacts,
                         Activity activity) {}

    @GET @Path("/health")
    public Map<String,Boolean> health() throws SQLException {
        try (Connection c = database.getConnection(); Statement q = c.createStatement()) {
            q.execute("SELECT 1 FROM journal LIMIT 0");
            return Map.of("ready", true);
        }
    }

    @GET @Path("/wallet")
    public Wallet wallet(@CookieParam("pf") String token) throws SQLException {
        try (Connection c = database.getConnection()) {
            // A balance and the first page must describe the same instant.
            c.setAutoCommit(false);
            try (Statement st = c.createStatement()) {
                st.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY");
                UUID owner = authorize(c, token);
                Contact user;
                long cents;
                try (PreparedStatement q = c.prepareStatement("SELECT handle,name,balance FROM wallets WHERE id=?")) {
                    q.setObject(1, owner);
                    try (ResultSet rows = q.executeQuery()) {
                        rows.next();
                        user = new Contact(rows.getString(1), rows.getString(2));
                        cents = rows.getLong(3);
                    }
                }
                var contacts = new ArrayList<Contact>();
                try (ResultSet rows = st.executeQuery("SELECT handle,name FROM wallets WHERE kind='contact' ORDER BY name")) {
                    while (rows.next()) contacts.add(new Contact(rows.getString(1),rows.getString(2)));
                }
                var wallet = new Wallet(user, cents, "PEN", contacts, page(c, owner, Long.MAX_VALUE));
                c.commit();
                return wallet;
            } catch (SQLException | RuntimeException e) {
                c.rollback();
                throw e;
            }
        }
    }

    @GET @Path("/activity")
    public Activity activity(@CookieParam("pf") String token, @QueryParam("before") String before)
            throws SQLException {
        try (Connection c = database.getConnection()) {
            UUID owner = authorize(c, token);
            long cursor = before == null ? Long.MAX_VALUE : Long.parseLong(before);
            if (cursor <= 0) throw failure(400,"INVALID_CURSOR");
            return page(c, owner, cursor);
        } catch (NumberFormatException e) {
            throw failure(400,"INVALID_CURSOR");
        }
    }

    @GET @Path("/contacts/{alias}")
    public Contact contact(@CookieParam("pf") String token, @PathParam("alias") String alias) throws SQLException {
        try (Connection c = database.getConnection();
             PreparedStatement q = c.prepareStatement("SELECT handle,name FROM wallets WHERE handle=? AND kind <> 'fund'")) {
            authorize(c, token);
            q.setString(1, alias.toLowerCase(Locale.ROOT));
            try (ResultSet rows = q.executeQuery()) {
                if (!rows.next()) throw failure(404,"UNKNOWN_RECIPIENT");
                return new Contact(rows.getString(1),rows.getString(2));
            }
        }
    }

    @POST @Path("/transfers")
    @Consumes(MediaType.APPLICATION_JSON)
    public Response send(@CookieParam("pf") String token, @HeaderParam("Idempotency-Key") String key,
                         @HeaderParam("X-Wallet-Handle") String expected, JsonNode json) throws SQLException {
        try (Connection c = database.getConnection();
             PreparedStatement q = c.prepareStatement("SELECT * FROM send_money(?,?,?,?,?)")) {
            UUID owner = authorize(c, token);
            // Cookies are shared by tabs. Never debit a different session after account switching.
            if (expected != null) {
                try (PreparedStatement check = c.prepareStatement("SELECT 1 FROM wallets WHERE id=? AND handle=?")) {
                    check.setObject(1,owner);
                    check.setString(2,expected);
                    try (ResultSet rows = check.executeQuery()) {
                        if (!rows.next()) throw failure(409,"ACCOUNT_CHANGED");
                    }
                }
            }
            Payment payment;
            try {
                payment = Payment.parse(json, key);
            } catch (IllegalArgumentException e) {
                throw failure(400, e.getMessage());
            }
            q.setString(1,token);
            q.setString(2,payment.recipient());
            q.setLong(3,payment.amountCents());
            q.setString(4,payment.note());
            q.setObject(5,payment.key());
            UUID id;
            boolean replay;
            // The complete posting runs within this single, atomic PostgreSQL statement.
            try (ResultSet result = q.executeQuery()) {
                result.next();
                String error = result.getString("problem");
                if (error != null) throw failure(switch (error) {
                    case "UNAUTHORIZED" -> 401;
                    case "UNKNOWN_RECIPIENT" -> 404;
                    case "SELF_TRANSFER" -> 422;
                    default -> 409;
                }, error);
                id = result.getObject("transfer_id",UUID.class);
                replay = result.getBoolean("replay");
            }
            return Response.status(replay ? 200 : 201).entity(receipt(c,owner,id))
                    .header("Idempotency-Replayed", Boolean.toString(replay)).build();
        }
    }

    @GET @Path("/transfers/{id}")
    public Receipt transfer(@CookieParam("pf") String token, @PathParam("id") UUID id) throws SQLException {
        try (Connection c = database.getConnection()) {
            return receipt(c,authorize(c,token),id);
        }
    }

    private UUID authorize(Connection c, String token) throws SQLException {
        if (token != null) {
            try (PreparedStatement q = c.prepareStatement("SELECT session_owner(?)")) {
                q.setString(1,token);
                try (ResultSet rows = q.executeQuery()) {
                    rows.next();
                    UUID id = rows.getObject(1,UUID.class);
                    if (id != null) return id;
                }
            }
        }
        throw failure(401,"UNAUTHORIZED");
    }

    private Receipt receipt(Connection c, UUID owner, UUID id) throws SQLException {
        try (PreparedStatement q = c.prepareStatement(HISTORY + " AND j.id=?")) {
            q.setObject(1, owner);
            q.setObject(2, owner);
            q.setObject(3, id);
            try (ResultSet rows = q.executeQuery()) {
                if (!rows.next()) throw failure(404,"NOT_FOUND");
                return read(rows);
            }
        }
    }

    private Activity page(Connection c, UUID owner, long before) throws SQLException {
        try (PreparedStatement q = c.prepareStatement(HISTORY + " AND j.seq < ? ORDER BY j.seq DESC LIMIT ?")) {
            q.setObject(1,owner);
            q.setObject(2,owner);
            q.setLong(3,before);
            q.setInt(4,PAGE+1);
            var items = new ArrayList<Receipt>();
            try (ResultSet rows = q.executeQuery()) {
                while (rows.next()) items.add(read(rows));
            }
            Long next = null;
            if (items.size() > PAGE) {
                items.removeLast();
                next = items.getLast().seq();
            }
            return new Activity(items,next);
        }
    }

    private Receipt read(ResultSet row) throws SQLException {
        return new Receipt(row.getLong(1),row.getObject(2,UUID.class),
                new Contact(row.getString(3),row.getString(4)),
                new Contact(row.getString(5),row.getString(6)),
                row.getLong(7),row.getString(8),row.getTimestamp(9).toInstant().toString());
    }

    private WebApplicationException failure(int status, String error) {
        return new WebApplicationException(Response.status(status).type(MediaType.APPLICATION_JSON)
                .entity(Map.of("error",error)).build());
    }
}
