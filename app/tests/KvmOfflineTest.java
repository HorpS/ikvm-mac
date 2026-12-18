import java.nio.file.*;
import java.security.Security;
import java.util.*;
import org.w3c.dom.Document;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Cross-platform tests for the desktop launcher's core, with no BMC or GUI required. */
public final class KvmOfflineTest {
    private static final String DOC = "<jnlp codebase=\"https://bmc.example:8443/\">"
        + "<information><title>Insyde Java iKVM Viewer</title></information>"
        + "<resources><j2se version=\"1.6.0+\" initial-heap-size=\"32M\"/><jar href=\"iKVM.jar\"/></resources>"
        + "<resources os=\"Windows\" arch=\"amd64\"><nativelib href=\"libwin_x86_64.jar\"/></resources>"
        + "<resources os=\"Mac OS X\" arch=\"x86_64\"><nativelib href=\"libmac_x86_64.jar\"/></resources>"
        + "<application-desc main-class=\"tw.com.insyde.ikvm.KVMMain\"><argument>bmc.example</argument>"
        + "<argument>2</argument><argument>1</argument><argument>5902</argument><argument>627</argument><argument>en</argument></application-desc></jnlp>";

    private static void verify(boolean condition) {
        if (!condition) throw new AssertionError("Unexpected result");
    }

    private static void reject(Path file, String invalid) throws Exception {
        Files.write(file, invalid.getBytes(UTF_8));
        try { Kvm.validate(file, true); }
        catch (Exception expected) { return; }
        throw new AssertionError("Accepted invalid JNLP");
    }

    public static void main(String[] args) throws Exception {
        Path work = Files.createTempDirectory("ikvm-test-");
        try {
            Path file = work.resolve("launch.jnlp");
            Files.write(file, DOC.getBytes(UTF_8));
            Kvm.Launch launch = Kvm.validate(file, true);
            verify(launch.site.equals("https://bmc.example:8443") && launch.kvmPort == 5902 && launch.mediaPort == 627 && launch.media);
            verify(Kvm.validate(file, false).site.equals(launch.site));
            Path pinned = work.resolve("pinned.jnlp");
            Kvm.writePinned(launch, pinned, "1.8.0_513");
            Document doc = Kvm.parse(Files.readAllBytes(pinned));
            verify(doc.getElementsByTagName("j2se").item(0).getAttributes().getNamedItem("version").getNodeValue().equals("1.8.0_513"));
            verify(doc.getElementsByTagName("j2se").item(0).getAttributes().getNamedItem("initial-heap-size").getNodeValue().equals("32M"));
            verify(doc.getElementsByTagName("resources").item(0).getAttributes().getNamedItem("arch").getNodeValue().equals("amd64 x86_64"));
            verify(doc.getElementsByTagName("argument").item(5).getTextContent().equals("en"));
            verify(doc.getElementsByTagName("nativelib").getLength() == 2);
            verify(Kvm.sameSite("https://bmc.example/", "https://bmc.example:443"));
            verify(!Kvm.sameSite("https://other.example", "https://bmc.example:443"));
            reject(file, DOC.replace("https://bmc", "https://other"));
            reject(file, DOC.replace("libwin_x86_64.jar", "external.jar"));
            reject(file, DOC.replace("version=\"1.6.0+\"", "version=\"1.6.0+\" java-vm-args=\"unsafe\""));
            reject(file, DOC.replace("<argument>1</argument>", "<argument>3</argument>"));
            reject(file, "<!DOCTYPE jnlp [<!ENTITY foo SYSTEM 'file:///etc/passwd'>]>" + DOC);
            Files.write(file, DOC.replace("<j2se version=\"1.6.0+\" initial-heap-size=\"32M\"/>", "").getBytes(UTF_8));
            Kvm.writePinned(Kvm.validate(file, true), pinned, "1.8.0_513");
            verify(Kvm.parse(Files.readAllBytes(pinned)).getElementsByTagName("j2se").getLength() == 1);

            String disabled = Security.getProperty("jdk.tls.disabledAlgorithms");
            if (disabled != null && disabled.contains("TLS_RSA_*")) {
                for (boolean media : Arrays.asList(true, false)) {
                    Path policy = work.resolve("viewer.security");
                    Files.write(policy, Kvm.policy(media).getBytes(UTF_8));
                    String executable = Kvm.WINDOWS ? "java.exe" : "java";
                    ProcessBuilder process = new ProcessBuilder(Kvm.JAVA_BIN.resolve(executable).toString(),
                        "-Djava.security.properties=" + policy.toUri().toASCIIString(), "-cp",
                        System.getProperty("java.class.path"), "Kvm", "--cipher-check", media ? "1" : "2");
                    Kvm.configureJava(process);
                    Kvm.run(process, null, System.out::println);
                }
            } else {
                System.out.println("TLS check skipped: this test runtime does not use Oracle's RSA wildcard policy.");
            }
            System.out.println("Desktop launcher offline checks passed.");
        } finally {
            try (java.util.stream.Stream<Path> files = Files.list(work)) {
                for (Path file : (Iterable<Path>)files::iterator) Files.delete(file);
            }
            Files.delete(work);
        }
    }
}
