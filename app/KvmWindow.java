import java.awt.*;
import java.awt.event.*;
import java.net.URL;
import java.nio.file.Path;
import java.util.List;
import java.util.concurrent.ExecutionException;
import java.util.function.Consumer;
import javax.swing.*;
import javax.swing.border.EmptyBorder;
import javax.swing.border.CompoundBorder;
import javax.swing.border.LineBorder;
import javax.swing.plaf.basic.BasicButtonUI;
import javax.swing.plaf.basic.BasicGraphicsUtils;

final class KvmWindow extends JFrame {
    private static final long serialVersionUID = 1L;

    KvmWindow() {
        super("KVMFuse");
        KvmPanel panel = new KvmPanel();
        URL icon = KvmWindow.class.getResource("/icon.png");
        if (icon != null) setIconImage(new ImageIcon(icon).getImage());
        setDefaultCloseOperation(DO_NOTHING_ON_CLOSE);
        addWindowListener(new WindowAdapter() {
            @Override public void windowClosing(WindowEvent event) {
                if (panel.isBusy()) {
                    JOptionPane.showMessageDialog(KvmWindow.this, "Close the console before closing the launcher.");
                } else {
                    dispose();
                }
            }
        });
        setContentPane(panel);
        getRootPane().setDefaultButton(panel.defaultButton());
        pack();
        setMinimumSize(getSize());
        setLocationRelativeTo(null);
        panel.selectLatest();
    }
}

final class KvmPanel extends JPanel {
    private static final long serialVersionUID = 1L;
    private static final Color BACKGROUND = new Color(0x101826);
    private static final Color CARD = new Color(0x192537);
    private static final Color FIELD = new Color(0x111D2D);
    private static final Color BORDER = new Color(0x30425B);
    private static final Color TEXT = new Color(0xF2F6FC);
    private static final Color MUTED = new Color(0xA7B6C9);
    private static final Color ACCENT = new Color(0x44DCE5);

    private final JTextField fileField = new JTextField();
    private final JLabel address = label("No console selected", 20, Font.BOLD, TEXT);
    private final JLabel details = label("Choose a console file to continue", 12, Font.PLAIN, MUTED);
    private final JTextArea status = new JTextArea(4, 40);
    private final JButton latest = new AppButton("Latest download", false);
    private final JButton browse = new AppButton("Browse…", false);
    private final JButton open = new AppButton("Open console", true);
    private final JButton add = new AppButton("Add Java exception", false);
    private final JButton settings = new AppButton("Java settings", false);
    private Kvm.Launch selected;
    private boolean busy;

    KvmPanel() {
        super(new BorderLayout(0, 16));
        setBackground(BACKGROUND);
        setBorder(new EmptyBorder(22, 24, 22, 24));
        add(header(), BorderLayout.NORTH);

        JPanel selection = card(new BorderLayout(0, 10));
        selection.add(label("Launch file", 13, Font.BOLD, TEXT), BorderLayout.NORTH);
        fileField.setEditable(false);
        fileField.setColumns(22);
        fileField.setFont(fileField.getFont().deriveFont(Font.PLAIN, 13f));
        fileField.setBackground(FIELD);
        fileField.setForeground(TEXT);
        fileField.setCaretColor(TEXT);
        fileField.setSelectionColor(BORDER);
        fileField.setSelectedTextColor(TEXT);
        fileField.setBorder(new CompoundBorder(new LineBorder(BORDER, 1, true), new EmptyBorder(8, 10, 8, 10)));
        JPanel fileRow = transparent(new BorderLayout(8, 0));
        fileRow.add(fileField, BorderLayout.CENTER);
        JPanel fileButtons = transparent(new FlowLayout(FlowLayout.RIGHT, 8, 0));
        fileButtons.add(latest);
        fileButtons.add(browse);
        fileRow.add(fileButtons, BorderLayout.EAST);
        selection.add(fileRow, BorderLayout.CENTER);

        JPanel connection = card(new BorderLayout(0, 6));
        connection.add(label("Management address", 12, Font.BOLD, MUTED), BorderLayout.NORTH);
        connection.add(address, BorderLayout.CENTER);
        connection.add(details, BorderLayout.SOUTH);
        JPanel fields = transparent(new BorderLayout(0, 12));
        fields.add(selection, BorderLayout.NORTH);
        fields.add(connection, BorderLayout.CENTER);

        JPanel activity = card(new BorderLayout(0, 10));
        activity.add(label("Activity", 13, Font.BOLD, TEXT), BorderLayout.NORTH);
        status.setEditable(false);
        status.setLineWrap(true);
        status.setWrapStyleWord(true);
        status.setFont(new Font(Font.MONOSPACED, Font.PLAIN, 12));
        status.setBackground(FIELD);
        status.setForeground(TEXT);
        status.setCaretColor(TEXT);
        status.setSelectionColor(BORDER);
        status.setSelectedTextColor(TEXT);
        status.setBorder(new EmptyBorder(10, 10, 10, 10));
        JScrollPane scroller = new JScrollPane(status);
        scroller.setBorder(new LineBorder(BORDER, 1, true));
        scroller.getViewport().setBackground(FIELD);
        activity.add(scroller, BorderLayout.CENTER);

        JPanel center = transparent(new BorderLayout(0, 12));
        center.add(fields, BorderLayout.NORTH);
        center.add(activity, BorderLayout.CENTER);
        add(center, BorderLayout.CENTER);

        JPanel actions = transparent(new BorderLayout());
        JPanel utilities = transparent(new FlowLayout(FlowLayout.LEFT, 8, 0));
        utilities.add(settings);
        utilities.add(add);
        actions.add(utilities, BorderLayout.WEST);
        actions.add(open, BorderLayout.EAST);
        add(actions, BorderLayout.SOUTH);

        latest.addActionListener(event -> selectLatest());
        browse.addActionListener(event -> browse());
        open.addActionListener(event -> openConsole());
        add.addActionListener(event -> addException());
        settings.addActionListener(event -> {
            try { Kvm.settings(); }
            catch (Exception error) { showError(error); }
        });
    }

    boolean isBusy() { return busy; }
    JButton defaultButton() { return open; }

    private JPanel header() {
        JPanel header = transparent(new BorderLayout(12, 0));
        URL resource = KvmWindow.class.getResource("/icon.png");
        if (resource != null) {
            Image icon = new ImageIcon(resource).getImage();
            header.add(new JLabel(new ImageIcon(icon.getScaledInstance(48, 48, Image.SCALE_SMOOTH))), BorderLayout.WEST);
        }
        JPanel wordmark = transparent(new BorderLayout(0, 4));
        wordmark.add(label("KVMFuse", 24, Font.BOLD, TEXT), BorderLayout.CENTER);
        wordmark.add(label("Remote server console", 13, Font.PLAIN, MUTED), BorderLayout.SOUTH);
        header.add(wordmark, BorderLayout.CENTER);
        return header;
    }

    private static JLabel label(String text, int size, int weight, Color color) {
        JLabel label = new JLabel(text);
        label.setFont(label.getFont().deriveFont(weight, (float) size));
        label.setForeground(color);
        return label;
    }

    private static JPanel transparent(LayoutManager layout) {
        JPanel panel = new JPanel(layout);
        panel.setOpaque(false);
        return panel;
    }

    private static JPanel card(LayoutManager layout) {
        JPanel panel = new JPanel(layout) {
            private static final long serialVersionUID = 1L;
            @Override protected void paintComponent(Graphics graphics) {
                Graphics2D paint = (Graphics2D) graphics.create();
                paint.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
                paint.setColor(CARD);
                paint.fillRoundRect(0, 0, getWidth() - 1, getHeight() - 1, 16, 16);
                paint.setColor(BORDER);
                paint.drawRoundRect(0, 0, getWidth() - 1, getHeight() - 1, 16, 16);
                paint.dispose();
            }
        };
        panel.setOpaque(false);
        panel.setBorder(new EmptyBorder(14, 16, 14, 16));
        return panel;
    }

    private static final class AppButton extends JButton {
        private static final long serialVersionUID = 1L;
        private final boolean primary;

        AppButton(String text, boolean primary) {
            super(text);
            this.primary = primary;
            setUI(new BasicButtonUI() {
                @Override protected void paintText(Graphics graphics, AbstractButton button, Rectangle rect, String text) {
                    graphics.setColor(button.isEnabled() ? button.getForeground() : MUTED);
                    BasicGraphicsUtils.drawStringUnderlineCharAt(graphics, text, button.getDisplayedMnemonicIndex(),
                            rect.x, rect.y + graphics.getFontMetrics().getAscent());
                }
            });
            setFont(getFont().deriveFont(Font.BOLD, 13f));
            setForeground(primary ? BACKGROUND : TEXT);
            setContentAreaFilled(false);
            setBorderPainted(false);
            setFocusPainted(false);
            setRolloverEnabled(true);
            setOpaque(false);
            setBorder(new EmptyBorder(10, 13, 10, 13));
            setCursor(Cursor.getPredefinedCursor(Cursor.HAND_CURSOR));
        }

        @Override protected void paintComponent(Graphics graphics) {
            Graphics2D paint = (Graphics2D) graphics.create();
            paint.setRenderingHint(RenderingHints.KEY_ANTIALIASING, RenderingHints.VALUE_ANTIALIAS_ON);
            ButtonModel model = getModel();
            Color fill = primary ? ACCENT : FIELD;
            if (!isEnabled()) fill = CARD;
            else if (model.isPressed()) fill = primary ? ACCENT.darker() : BORDER;
            else if (model.isRollover()) fill = primary ? ACCENT.brighter() : BORDER;
            paint.setColor(fill);
            paint.fillRoundRect(0, 0, getWidth() - 1, getHeight() - 1, 10, 10);
            paint.setColor(hasFocus() ? TEXT : primary && isEnabled() ? ACCENT : BORDER);
            paint.drawRoundRect(0, 0, getWidth() - 1, getHeight() - 1, 10, 10);
            paint.dispose();
            super.paintComponent(graphics);
        }
    }

    private void browse() {
        JFileChooser chooser = new JFileChooser(Kvm.downloads().toFile());
        chooser.setFileFilter(new javax.swing.filechooser.FileFilter() {
            public boolean accept(java.io.File file) { return file.isDirectory() || Kvm.looksLikeJnlp(file.toPath()); }
            public String getDescription() { return "Java Web Start launch files"; }
        });
        if (chooser.showOpenDialog(this) == JFileChooser.APPROVE_OPTION) {
            select(chooser.getSelectedFile().toPath());
        }
    }

    void selectLatest() {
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
        address.setToolTipText(launch.site);
        String description = launch.title;
        if (launch.kvmPort > 0) description += "  •  KVM port " + launch.kvmPort;
        if (launch.mediaPort > 0) description += "  •  Virtual media port " + launch.mediaPort;
        details.setText(description);
        details.setToolTipText(description);
        status.setText("Ready to open console.");
        updateButtons();
    }

    private void clearSelection(String message) {
        selected = null;
        fileField.setText("");
        fileField.setToolTipText(null);
        address.setText("No console selected");
        address.setToolTipText(null);
        details.setText("Choose a console file to continue");
        details.setToolTipText(null);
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
        JOptionPane.showMessageDialog(this, message, "KVMFuse", JOptionPane.ERROR_MESSAGE);
    }
}
