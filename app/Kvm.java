import java.io.*;
import java.net.URI;
import java.nio.ByteBuffer;
import java.nio.channels.*;
import java.nio.file.*;
import java.security.Security;
import java.util.*;
import java.util.function.Consumer;
import java.util.stream.*;
import javax.net.ssl.*;
import javax.swing.*;
import javax.xml.XMLConstants;
import javax.xml.parsers.*;
import javax.xml.transform.*;
import javax.xml.transform.dom.DOMSource;
import javax.xml.transform.stream.StreamResult;
import javax.xml.xpath.*;
import org.w3c.dom.*;
import org.xml.sax.*;
import org.xml.sax.helpers.DefaultHandler;
import static java.nio.charset.StandardCharsets.*;
import static java.nio.file.StandardOpenOption.*;
import static java.nio.file.LinkOption.NOFOLLOW_LINKS;

/** Desktop and command-line launcher for the Insyde AES-256 console. */
public final class Kvm {
    static final boolean WINDOWS = System.getProperty("os.name").startsWith("Windows");
    static final boolean MAC = System.getProperty("os.name").startsWith("Mac");
    static final Path HOME = Paths.get(System.getProperty("user.home"));
    static final Path JAVA_HOME = Paths.get(System.getProperty("java.home"));
    static final Path JAVA_BIN = JAVA_HOME.resolve("bin");
    static final int MAX_JNLP_BYTES = 1024 * 1024;
    static final String RSA = "TLS_RSA_WITH_AES_";
    static final String[] RULES = {
        "boolean(/jnlp[starts-with(@codebase,'https://') and not(@href) and information/title='Insyde Java iKVM Viewer' and count(//jar)=1 and resources/jar[@href='iKVM.jar']])",
        "boolean(/jnlp[count(//application-desc)=1 and application-desc[@main-class='tw.com.insyde.ikvm.KVMMain' and argument[2]='2' and (argument[3]='1' or argument[3]='2') and count(argument)=6]])",
        "boolean(/jnlp[not(//extension | //installer-desc | //applet-desc | //component-desc | //java | //jre | //update | //icon | //shortcut | //association | //related-content | //@java-vm-args | //@xml:base)])",
        "boolean(/jnlp[not(//*[@href and not(self::jar or self::nativelib)]) and not(//nativelib[not(parent::resources) or not(@href='libwin_x86.jar' or @href='libwin_x86_64.jar' or @href='liblinux_x86.jar' or @href='liblinux_x86_64.jar' or @href='libmac_x86_64.jar')])])",
        "boolean(/jnlp[not(//property[not((@name='jnlp.packEnabled' or @name='jnlp.versionEnabled') and (@value='true' or @value='false'))]) and not(//resources/*[not(self::j2se or self::jar or self::nativelib or self::property)])])",
    };

    static final class Launch {
        final Path file;
        final byte[] contents;
        final String site;
        final int kvmPort;
        final int mediaPort;
        final boolean media;

        Launch(Path file, byte[] contents, String site, int kvmPort, int mediaPort, boolean media) {
            this.file = file;
            this.contents = contents;
            this.site = site;
            this.kvmPort = kvmPort;
            this.mediaPort = mediaPort;
            this.media = media;
        }
    }

    static void require(boolean condition, String message) throws IOException {
        if (!condition) throw new IOException(message);
    }

    static Path downloads() {
        String path = System.getenv("IKVM_DOWNLOADS");
        return path == null || path.isEmpty() ? HOME.resolve("Downloads") : Paths.get(path);
    }

    static Path latest() throws IOException {
        Path dir = downloads();
        require(Files.isDirectory(dir), "Downloads folder not found. Choose a JNLP file.");
        try (Stream<Path> entries = Files.list(dir)) {
            return entries.filter(path -> Files.isRegularFile(path, NOFOLLOW_LINKS)
                    && path.getFileName().toString().toLowerCase(Locale.ROOT).matches("launch.*\\.jnlp"))
                .max(Comparator.comparingLong(path -> path.toFile().lastModified()))
                .orElseThrow(() -> new IOException("Download a fresh launch.jnlp from your management interface."));
        }
    }

    static Document parse(byte[] bytes) throws Exception {
        DocumentBuilderFactory factory = DocumentBuilderFactory.newInstance();
        factory.setFeature(XMLConstants.FEATURE_SECURE_PROCESSING, true);
        factory.setFeature("http://apache.org/xml/features/disallow-doctype-decl", true);
        factory.setAttribute(XMLConstants.ACCESS_EXTERNAL_DTD, "");
        factory.setAttribute(XMLConstants.ACCESS_EXTERNAL_SCHEMA, "");
        factory.setExpandEntityReferences(false);
        factory.setXIncludeAware(false);
        DocumentBuilder builder = factory.newDocumentBuilder();
        builder.setErrorHandler(new DefaultHandler() {
            public void error(SAXParseException error) throws SAXException { throw error; }
            public void fatalError(SAXParseException error) throws SAXException { throw error; }
        });
        try {
            return builder.parse(new ByteArrayInputStream(bytes));
        } catch (SAXException error) {
            throw new IOException("Invalid JNLP document.");
        }
    }

    static int port(String text) throws IOException {
        require(text.matches("[0-9]{1,5}"), "Invalid port in launch file.");
        int value = Integer.parseInt(text);
        require(value > 0 && value <= 65535, "Invalid port in launch file.");
        return value;
    }

    static String site(URI uri) throws IOException {
        String host = uri.getHost();
        require("https".equalsIgnoreCase(uri.getScheme()) && host != null && uri.getUserInfo() == null
                && uri.getQuery() == null && uri.getFragment() == null
                && ("".equals(uri.getPath()) || "/".equals(uri.getPath()))
                && host.matches("[A-Za-z0-9.-]+") && !host.startsWith(".")
                && !host.endsWith(".") && !host.contains(".."), "Expected a root HTTPS address.");
        int value = uri.getPort() < 0 ? 443 : port(Integer.toString(uri.getPort()));
        return "https://" + host.toLowerCase(Locale.ROOT) + ":" + value;
    }

    static byte[] snapshot(Path file) throws IOException {
        require(file.getFileName().toString().toLowerCase(Locale.ROOT).endsWith(".jnlp")
                && Files.isRegularFile(file, NOFOLLOW_LINKS), "Choose a regular JNLP file.");
        try (InputStream stream = Files.newInputStream(file, READ, NOFOLLOW_LINKS);
                ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            int count;
            while ((count = stream.read(buffer)) != -1) {
                require(bytes.size() + count < MAX_JNLP_BYTES, "JNLP file is too large.");
                bytes.write(buffer, 0, count);
            }
            return bytes.toByteArray();
        }
    }

    static Launch validate(Path file, boolean windows) throws Exception {
        Path path = file.toAbsolutePath();
        byte[] bytes = snapshot(path);
        Document doc = parse(bytes);
        XPath xpath = XPathFactory.newInstance().newXPath();
        for (String rule : RULES) {
            require("true".equals(xpath.evaluate(rule, doc)), "Unsupported Insyde launch descriptor or resource.");
        }
        String nativeLibrary = windows ? "libwin_x86_64.jar" : "libmac_x86_64.jar";
        require("true".equals(xpath.evaluate("boolean(//nativelib[@href='" + nativeLibrary + "'])", doc)),
                "The launch file does not include the required Intel 64-bit viewer library.");
        URI base = new URI(xpath.evaluate("/jnlp/@codebase", doc));
        String origin = site(base);
        String args = "/jnlp/application-desc/argument";
        require(base.getHost().equalsIgnoreCase(xpath.evaluate(args + "[1]", doc)), "Mismatched management address.");
        return new Launch(path, bytes, origin, port(xpath.evaluate(args + "[4]", doc)),
                port(xpath.evaluate(args + "[5]", doc)), "1".equals(xpath.evaluate(args + "[3]", doc)));
    }

    /** Pin the temporary Windows descriptor to the installed Intel Java 8 product. */
    static void writePinned(Launch launch, Path target, String version) throws Exception {
        require(version.matches("1\\.8\\.0_[0-9]+"), "Oracle Java 8 x64 is required.");
        Document doc = parse(launch.contents);
        XPath xpath = XPathFactory.newInstance().newXPath();
        Element resources = (Element) xpath.evaluate("/jnlp/resources[jar[@href='iKVM.jar']]", doc, XPathConstants.NODE);
        resources.setAttribute("arch", "amd64 x86_64");
        NodeList runtimes = doc.getElementsByTagName("j2se");
        if (runtimes.getLength() == 0) resources.insertBefore(doc.createElement("j2se"), resources.getFirstChild());
        for (int i = 0; i < runtimes.getLength(); i++) {
            Element runtime = (Element) runtimes.item(i);
            runtime.setAttribute("version", version);
            runtime.setAttribute("href", "http://java.sun.com/products/autodl/j2se");
        }
        TransformerFactory factory = TransformerFactory.newInstance();
        factory.setAttribute(XMLConstants.ACCESS_EXTERNAL_DTD, "");
        factory.setAttribute(XMLConstants.ACCESS_EXTERNAL_STYLESHEET, "");
        factory.newTransformer().transform(new DOMSource(doc), new StreamResult(target.toFile()));
    }

    static String policy(boolean media) throws IOException {
        String disabled = Security.getProperty("jdk.tls.disabledAlgorithms");
        require(disabled != null && disabled.contains("TLS_RSA_*"),
                "Java has an incompatible TLS policy. Run the RackPorter installer again.");
        List<String> other = new ArrayList<>();
        for (String cipher : Arrays.asList("256_GCM_SHA384", "128_GCM_SHA256", "256_CBC_SHA256", "128_CBC_SHA256")) {
            other.add(RSA + cipher);
        }
        if (!media) other.add(RSA + "128_CBC_SHA");
        return "jdk.tls.disabledAlgorithms=" + disabled.replace("TLS_RSA_*", String.join(", ", other)) + "\n";
    }

    static void cipherCheck(boolean media) throws Exception {
        Set<String> expected = new HashSet<>(Collections.singleton(RSA + "256_CBC_SHA"));
        if (media) expected.add(RSA + "128_CBC_SHA");
        try (SSLSocket socket = (SSLSocket) SSLContext.getDefault().getSocketFactory().createSocket()) {
            Set<String> enabled = Arrays.stream(socket.getEnabledCipherSuites())
                    .filter(name -> name.startsWith("TLS_RSA_")).collect(Collectors.toSet());
            require(enabled.equals(expected), "Unexpected enabled Java RSA cipher set.");
            for (String cipher : expected) socket.setEnabledCipherSuites(new String[]{cipher});
        }
        System.out.println("Java cipher check passed.");
    }

    static Path appJar() throws Exception {
        return Paths.get(Kvm.class.getProtectionDomain().getCodeSource().getLocation().toURI());
    }

    static void checkJava(Path security, boolean media, Consumer<String> log) throws Exception {
        String option = "-Djava.security.properties=" + security.toUri().toASCIIString();
        ProcessBuilder process = new ProcessBuilder(JAVA_BIN.resolve("java.exe").toString(), option,
                "-cp", appJar().toString(), Kvm.class.getName(), "--cipher-check", media ? "1" : "2");
        configureJava(process);
        run(process, null, log);
    }

    static void configureJava(ProcessBuilder process) {
        Map<String, String> env = process.environment();
        env.put("JAVA_HOME", JAVA_HOME.toString());
        env.put("JAVAWS_HOME", JAVA_HOME.toString());
        env.remove("_JAVA_OPTIONS");
        env.remove("JDK_JAVA_OPTIONS");
        env.remove("JAVA_TOOL_OPTIONS");
        env.remove("JAVAWS_VM_ARGS");
    }

    static Path macCommand(String name) throws IOException {
        Path command = HOME.resolve(".local/bin").resolve(name);
        require(Files.isExecutable(command), "Run the RackPorter macOS installer first.");
        return command;
    }

    static void launch(Launch file, boolean checkOnly, Consumer<String> log) throws Exception {
        require(WINDOWS || MAC, "This launcher supports Windows x64 and macOS.");
        Path work = Files.createTempDirectory("insyde-ikvm-");
        Path jnlp = work.resolve("launch.jnlp");
        Path security = work.resolve("viewer.security");
        try {
            if (MAC) {
                Files.write(jnlp, file.contents, CREATE_NEW);
                List<String> args = new ArrayList<>();
                args.add(macCommand("kvm").toString());
                if (checkOnly) args.add("check");
                args.add(jnlp.toString());
                run(new ProcessBuilder(args), checkOnly ? null : "yes\n", log);
            } else {
                String arch = System.getProperty("os.arch");
                require("amd64".equals(arch) || "x86_64".equals(arch), "Oracle Java 8 x64 is required.");
                writePinned(file, jnlp, System.getProperty("java.version"));
                Files.write(security, policy(file.media).getBytes(US_ASCII), CREATE_NEW);
                checkJava(security, file.media, log);
                if (!checkOnly) {
                    String flag = "-Djava.security.properties=" + security.toUri().toASCIIString();
                    ProcessBuilder process = new ProcessBuilder(JAVA_BIN.resolve("javaws.exe").toString(),
                            "-Xnosplash", "-wait", "-J" + flag, jnlp.toString());
                    configureJava(process);
                    process.environment().put("JAVA_TOOL_OPTIONS", flag);
                    run(process, null, log);
                }
            }
        } finally {
            work.toFile().deleteOnExit();
            for (Path path : Arrays.asList(security, jnlp, work)) {
                try { Files.deleteIfExists(path); }
                catch (IOException error) { path.toFile().deleteOnExit(); }
            }
        }
    }

    static void run(ProcessBuilder builder, String input, Consumer<String> log) throws Exception {
        builder.redirectErrorStream(true);
        Process process = builder.start();
        try (OutputStream stream = process.getOutputStream()) {
            if (input != null) stream.write(input.getBytes(UTF_8));
        }
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(process.getInputStream()))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (!line.matches("(?i).*(session|token|password|authorization|cookie).*")) log.accept(line);
            }
        }
        require(process.waitFor() == 0, "Viewer command failed. Review the Java message or run kvm check.");
    }

    static boolean sameSite(String entry, String site) {
        String clean = entry.trim().replaceFirst("/$", "");
        return clean.equalsIgnoreCase(site) || (site.endsWith(":443") && clean.equalsIgnoreCase(site.substring(0, site.length() - 4)));
    }

    static void addException(String site, Consumer<String> log) throws Exception {
        if (MAC) {
            run(new ProcessBuilder(macCommand("kvm").toString(), "add", site), "yes\n", log);
            return;
        }
        Path deployment = HOME.resolve("AppData/LocalLow/Sun/Java/Deployment");
        Path props = deployment.resolve("deployment.properties");
        if (Files.exists(props)) {
            Properties settings = new Properties();
            try (InputStream stream = Files.newInputStream(props)) { settings.load(stream); }
            require(!settings.containsKey("deployment.user.security.exception.sites")
                    && !Boolean.parseBoolean(settings.getProperty("deployment.user.profile.roaming"))
                    && !Boolean.parseBoolean(settings.getProperty("deployment.roaming.profile")),
                    "Custom Java security settings detected. Use Java Settings to manage the exception list.");
        }
        Path list = deployment.resolve("security/exception.sites");
        require(!Files.exists(list, NOFOLLOW_LINKS) || Files.isRegularFile(list, NOFOLLOW_LINKS),
                "Unexpected exception list. Use Java Settings.");
        Files.createDirectories(list.getParent());
        try (FileChannel channel = FileChannel.open(list, CREATE, READ, WRITE, NOFOLLOW_LINKS);
                FileLock lock = channel.lock()) {
            require(channel.size() < 4 * 1024 * 1024, "Please manage this large exception list using Java Settings.");
            ByteBuffer bytes = ByteBuffer.allocate((int) channel.size());
            while (bytes.hasRemaining() && channel.read(bytes) > 0) {}
            String current = new String(bytes.array(), UTF_8);
            if (Arrays.stream(current.split("\\r?\\n")).anyMatch(line -> sameSite(line, site))) {
                log.accept("Site already listed.");
                return;
            }
            String prefix = !current.isEmpty() && !current.endsWith("\n") ? "\r\n" : "";
            ByteBuffer data = UTF_8.encode(prefix + site + "\r\n");
            channel.position(channel.size());
            while (data.hasRemaining()) channel.write(data);
            channel.force(true);
        }
        log.accept("Java exception added for " + site);
    }

    static void settings() throws IOException {
        Path command = MAC ? macCommand("jsec") : JAVA_BIN.resolve("javacpl.exe");
        new ProcessBuilder(command.toString()).start();
    }

    static boolean confirm(String message) throws IOException {
        System.out.print(message + " [y/N] ");
        String answer = new BufferedReader(new InputStreamReader(System.in)).readLine();
        return "y".equalsIgnoreCase(answer) || "yes".equalsIgnoreCase(answer);
    }

    static void cli(String[] args) throws Exception {
        String command = args.length == 0 ? "" : args[0];
        if ("help".equals(command) || "--help".equals(command)) {
            System.out.println("kvm [FILE]        Open the latest or specified console JNLP\n"
                    + "kvm check [FILE]  Validate a JNLP and Java ciphers\n"
                    + "kvm add [HOST]    Confirm a trusted Java exception\n"
                    + "jsec              Open Java Settings");
            return;
        }
        if ("security".equals(command)) { settings(); return; }
        if ("add".equals(command)) {
            require(args.length <= 2, "Expected kvm add [HOST].");
            String origin = args.length == 1 ? validate(latest(), WINDOWS).site
                    : site(new URI(args[1].contains("://") ? args[1] : "https://" + args[1]));
            if (confirm("Allow Java applications from " + origin + " through the exception list?")) {
                addException(origin, System.out::println);
            }
            return;
        }
        boolean check = "check".equals(command) || "--check".equals(command);
        int first = check ? 1 : 0;
        require(args.length - first <= 1, "Choose one JNLP file.");
        Launch file = validate(args.length == first ? latest() : Paths.get(args[first]), WINDOWS);
        if (check || confirm("Run viewer code from " + file.site + "?")) launch(file, check, System.out::println);
    }

    public static void main(String[] args) {
        try {
            if (args.length > 0 && "--cipher-check".equals(args[0])) {
                require(args.length == 2, "Invalid cipher check mode.");
                cipherCheck("1".equals(args[1]));
            } else if (args.length > 0 && "--cli".equals(args[0])) {
                cli(Arrays.copyOfRange(args, 1, args.length));
            } else {
                UIManager.setLookAndFeel(UIManager.getSystemLookAndFeelClassName());
                SwingUtilities.invokeLater(() -> new KvmWindow().setVisible(true));
            }
        } catch (Exception error) {
            System.err.println("RackPorter: " + error.getMessage());
            System.exit(1);
        }
    }
}
