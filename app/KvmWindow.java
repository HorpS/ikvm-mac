import java.awt.*;
import java.awt.event.*;
import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.ExecutionException;
import java.util.function.Consumer;
import javax.swing.*;
import javax.swing.border.EmptyBorder;
import javax.swing.filechooser.FileNameExtensionFilter;

final class KvmWindow extends JFrame {
    private static final long serialVersionUID = 1L;
    private final JTextField fileField = new JTextField();
    private final JLabel address = new JLabel("Select a console JNLP file.");
    private final JTextArea status = new JTextArea(5, 40);
    private final JButton latest = new JButton("Latest download");
    private final JButton browse = new JButton("Browse…");
    private final JButton open = new JButton("Open console");
    private final JButton add = new JButton("Add Java exception");
    private final JButton settings = new JButton("Java settings");
    private Kvm.Launch selected;
    private boolean busy;

    KvmWindow() {
        super("RackPorter");
        setDefaultCloseOperation(DO_NOTHING_ON_CLOSE);
        addWindowListener(new WindowAdapter() {
            @Override public void windowClosing(WindowEvent event) {
                if (busy) {
                    JOptionPane.showMessageDialog(KvmWindow.this, "Close the console before closing the launcher.");
                } else {
                    dispose();
                }
            }
        });

        JPanel panel = new JPanel(new BorderLayout(0, 14));
        panel.setBorder(new EmptyBorder(20, 20, 20, 20));

        JPanel selection = new JPanel(new BorderLayout(0, 8));
        selection.add(new JLabel("Console launch file"), BorderLayout.NORTH);
        fileField.setEditable(false);
        fileField.setColumns(26);
        selection.add(fileField, BorderLayout.CENTER);
        JPanel fileButtons = new JPanel(new FlowLayout(FlowLayout.RIGHT, 8, 0));
        fileButtons.add(latest);
        fileButtons.add(browse);
        selection.add(fileButtons, BorderLayout.SOUTH);
        panel.add(selection, BorderLayout.NORTH);

        JPanel center = new JPanel(new BorderLayout(0, 12));
        address.setFont(address.getFont().deriveFont(Font.BOLD));
        center.add(address, BorderLayout.NORTH);
        status.setEditable(false);
        status.setLineWrap(true);
        status.setWrapStyleWord(true);
        JScrollPane scroller = new JScrollPane(status);
        center.add(scroller, BorderLayout.CENTER);
        panel.add(center, BorderLayout.CENTER);

        JPanel actions = new JPanel(new FlowLayout(FlowLayout.RIGHT, 8, 0));
        actions.add(settings);
        actions.add(add);
        actions.add(open);
        panel.add(actions, BorderLayout.SOUTH);
        setContentPane(panel);
        getRootPane().setDefaultButton(open);
        pack();
        setMinimumSize(getSize());
        setLocationRelativeTo(null);

        latest.addActionListener(event -> selectLatest());
        browse.addActionListener(event -> browse());
        open.addActionListener(event -> openConsole());
        add.addActionListener(event -> addException());
        settings.addActionListener(event -> {
            try { Kvm.settings(); }
            catch (Exception error) { showError(error); }
        });
        selectLatest();
    }

    private void browse() {
        JFileChooser chooser = new JFileChooser(Kvm.downloads().toFile());
        chooser.setFileFilter(new FileNameExtensionFilter("Java Web Start (*.jnlp)", "jnlp"));
        if (chooser.showOpenDialog(this) == JFileChooser.APPROVE_OPTION) {
            select(chooser.getSelectedFile().toPath());
        }
    }

    private void selectLatest() {
        try { showSelection(Kvm.latest()); }
        catch (Exception error) { clearSelection(error.getMessage()); }
    }

    private void select(Path file) {
        try { showSelection(Kvm.validate(file, Kvm.WINDOWS)); }
        catch (Exception error) { clearSelection(error.getMessage()); }
    }

    private void showSelection(Kvm.Launch launch) {
        selected = launch;
        fileField.setText(launch.file.getFileName().toString());
        fileField.setToolTipText(launch.file.toString());
        address.setText(launch.site);
        String description = launch.title;
        if (launch.kvmPort > 0) description += "  •  KVM port " + launch.kvmPort;
        if (launch.mediaPort > 0) description += "  •  Virtual media port " + launch.mediaPort;
        status.setText(description);
        updateButtons();
    }

    private void clearSelection(String message) {
        selected = null;
        fileField.setText("");
        fileField.setToolTipText(null);
        address.setText("No console selected");
        status.setText(message == null ? "Download a fresh JNLP from your management interface." : message);
        updateButtons();
    }

    private void updateButtons() {
        browse.setEnabled(!busy);
        latest.setEnabled(!busy);
        settings.setEnabled(!busy);
        open.setEnabled(!busy && selected != null);
        add.setEnabled(!busy && selected != null);
    }

    private void openConsole() {
        Kvm.Launch file = selected;
        if (file == null) return;
        if (JOptionPane.showConfirmDialog(this, "Run " + file.title + " from " + file.site + "?",
                "Confirm console", JOptionPane.YES_NO_OPTION, JOptionPane.QUESTION_MESSAGE) != JOptionPane.YES_OPTION) return;
        work("Starting console…", "Console closed.", log -> Kvm.launch(file, false, log));
    }

    private void addException() {
        Kvm.Launch file = selected;
        if (file == null) return;
        if (JOptionPane.showConfirmDialog(this, "Allow Java applications from " + file.site
                + " through the exception list?\nOnly add sites you trust.", "Java exception",
                JOptionPane.YES_NO_OPTION, JOptionPane.WARNING_MESSAGE) != JOptionPane.YES_OPTION) return;
        work("Updating Java exception list…", "Java exception list checked.", log -> Kvm.addException(file.site, log));
    }

    @FunctionalInterface private interface Task { void run(Consumer<String> log) throws Exception; }

    private void work(String initial, String complete, Task task) {
        busy = true;
        status.setText(initial);
        updateButtons();
        new SwingWorker<Void, String>() {
            @Override protected Void doInBackground() throws Exception {
                task.run(line -> publish(line));
                return null;
            }
            @Override protected void process(List<String> lines) {
                for (String line : lines) status.append("\n" + line);
                int extra = status.getDocument().getLength() - 16000;
                if (extra > 0) status.replaceRange("", 0, extra);
                status.setCaretPosition(status.getDocument().getLength());
            }
            @Override protected void done() {
                try {
                    get();
                    status.append("\n" + complete);
                } catch (InterruptedException error) {
                    Thread.currentThread().interrupt();
                    showError(error);
                } catch (ExecutionException error) {
                    showError(error.getCause());
                } finally {
                    busy = false;
                    updateButtons();
                }
            }
        }.execute();
    }

    private void showError(Throwable error) {
        String message = error.getMessage() == null ? "The operation could not be completed." : error.getMessage();
        status.append("\n" + message);
        JOptionPane.showMessageDialog(this, message, "RackPorter", JOptionPane.ERROR_MESSAGE);
    }
}
