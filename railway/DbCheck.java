// Railway wrapper: can SonarQube use its database, and is the admin account still on the
// default password? Prints "state=fresh|default|ready" (fresh: no users yet, the first start
// creates them with admin/admin; default: admin is active and still has to change "admin";
// ready: anything else). Exit 10 = sign-in refused, 11 = no such database, 12 = no answer,
// 13 = anything else; the reason follows "detail=". Uses SonarQube's own Postgres driver.
import java.sql.*;

public class DbCheck {
    public static void main(String[] args) {
        String url = System.getenv("SONAR_JDBC_URL");
        DriverManager.setLoginTimeout(10);
        try (Connection c = DriverManager.getConnection(url,
                System.getenv("SONAR_JDBC_USERNAME"), System.getenv("SONAR_JDBC_PASSWORD"));
             Statement s = c.createStatement()) {
            String state = "fresh";
            ResultSet r = s.executeQuery("select to_regclass('users') is not null");
            r.next();
            if (r.getBoolean(1)) {
                r = s.executeQuery("select count(*), count(*) filter (where login = 'admin' "
                        + "and active and reset_password) from users");
                r.next();
                if (r.getLong(1) > 0) state = r.getLong(2) > 0 ? "default" : "ready";
            }
            System.out.println("state=" + state);
            System.exit(0);
        } catch (SQLException e) {
            String st = e.getSQLState() == null ? "" : e.getSQLState();
            String msg = String.valueOf(e.getMessage()).replace('\n', ' ');
            System.out.println("sqlstate=" + st + " detail=" + msg);
            if (st.equals("28P01") || st.equals("28000")) System.exit(10);
            if (st.equals("3D000")) System.exit(11);
            if (st.startsWith("08")) System.exit(12);
            System.exit(13);
        }
    }
}
