#include "Settings.hpp"
#include "ConfigurationFiles.hpp"
#include "Preview.hpp"
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QDialogButtonBox>
#include <QFrame>
#include <QJsonDocument>
#include <QKeyEvent>
#include <QLabel>
#include <QListWidget>
#include <QMessageBox>
#include <QPushButton>
#include <QScrollArea>
#include <QSet>
#include <QShortcut>
#include <QSignalBlocker>
#include <QSocketNotifier>
#include <QStackedWidget>
#include <QVBoxLayout>
#include <cerrno>
#include <cstdlib>
#include <pthread.h>
#include <signal.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <unistd.h>

int arpino_settings_attach(int ownerPid) {
    // The listener routes these to a signalfd. The child has no such loop.
    // Check the parent *after* subscribing, in case it exited during exec.
    sigset_t blocked;
    sigemptyset(&blocked);
    sigaddset(&blocked, SIGTERM);
    sigaddset(&blocked, SIGINT);
    sigaddset(&blocked, SIGHUP);
    return ownerPid > 1 && signal(SIGTERM, SIG_DFL) != SIG_ERR &&
           pthread_sigmask(SIG_UNBLOCK, &blocked, nullptr) == 0 &&
           prctl(PR_SET_PDEATHSIG, SIGTERM, 0, 0, 0) == 0 && getppid() == ownerPid;
}

SettingsDialog::SettingsDialog(const QJsonObject &initial, ArpinoSettingsUpdate update,
                               ArpinoSettingsFiles files, void *editor,
                               ArpinoLoginUpdate login)
    : config(initial["config"].toObject()), defaults(initial["defaults"].toObject()),
      scanCodes(initial["scanCodes"].toObject()), keys(initial["keys"].toObject()),
      baseLabels(initial["keyLabels"].toObject()),
      update(update), editor(editor), configurationFiles(new ConfigurationFiles(
          this, files, editor, false, initial["configurationPath"].toString())),
      savedFile(initial["savedFile"].toBool()) {
    setWindowTitle("Arpino Settings");
    setMinimumSize(860, 540);
    resize(900, 600);

    auto root = new QVBoxLayout(this);
    root->setContentsMargins(16, 16, 16, 14);
    root->setSpacing(12);
    auto body = new QHBoxLayout;
    body->setSpacing(16);
    root->addLayout(body, 1);
    sections = new QListWidget;
    sections->setObjectName("sections");
    sections->setAccessibleName("Settings sections");
    sections->setIconSize({22, 22});
    sections->setFixedWidth(184);
    sections->setHorizontalScrollBarPolicy(Qt::ScrollBarAlwaysOff);
    panes = new QStackedWidget;
    body->addWidget(sections);
    body->addWidget(panes, 1);

    generalPane(login);
    shortcutsPane();
    actionsPane();
    gridPane();
    movementPane();
    freeKeysPane();
    appearancePane(initial["palettes"].toArray());
    setLegend(baseLabels);
    connect(sections, &QListWidget::currentRowChanged, panes, &QStackedWidget::setCurrentIndex);
    // AT-SPI's Toggle changes the selection without moving the current
    // index. A selected pane must also be the one shown and tabbable.
    connect(sections, &QListWidget::itemSelectionChanged, this, [this] {
        const auto selection = sections->selectedItems();
        if (selection.size() == 1 && selection.first() != sections->currentItem())
            sections->setCurrentItem(selection.first());
    });
    sections->setCurrentRow(0);
    for (int i = 0; i < sections->count(); ++i) {
        auto jump = new QShortcut(QKeySequence(QString("Ctrl+%1").arg(i + 1)), this);
        connect(jump, &QShortcut::activated, this, [this, i] {
            sections->setFocus();
            sections->setCurrentRow(i);
        });
    }

    auto divider = new QFrame;
    divider->setFrameShape(QFrame::HLine);
    root->addWidget(divider);
    auto footer = new QHBoxLayout;
    root->addLayout(footer);
    status = new QLabel;
    status->setObjectName("status");
    status->setAccessibleName("Settings save status");
    status->setWordWrap(true);
    status->setTextFormat(Qt::PlainText);
    status->setMinimumHeight(fontMetrics().height() * 2 + 4);
    footer->addWidget(status, 1);
    auto buttons = new QDialogButtonBox;
    cancel = buttons->addButton("Discard Invalid Changes", QDialogButtonBox::ResetRole);
    cancel->setObjectName("cancelDraft");
    undo = buttons->addButton("Undo", QDialogButtonBox::ActionRole);
    undo->setObjectName("undo");
    redo = buttons->addButton("Redo", QDialogButtonBox::ActionRole);
    redo->setObjectName("redo");
    undo->setToolTip("Undo the last saved change (Ctrl+Z)");
    redo->setToolTip("Redo a change (Ctrl+Shift+Z)");
    auto close = buttons->addButton(QDialogButtonBox::Close);
    close->setObjectName("close");
    connect(undo, &QPushButton::clicked, this, [this] { history(false); });
    connect(redo, &QPushButton::clicked, this, [this] { history(true); });
    connect(new QShortcut(QKeySequence::Undo, this), &QShortcut::activated, undo, &QPushButton::click);
    connect(new QShortcut(QKeySequence::Redo, this), &QShortcut::activated, redo, &QPushButton::click);
    connect(cancel, &QPushButton::clicked, this, &SettingsDialog::resetDraft);
    connect(close, &QPushButton::clicked, this, &SettingsDialog::reject);
    footer->addWidget(buttons);
    for (auto button : findChildren<QPushButton *>()) button->setAutoDefault(false);
    sections->setFocus();
    loading = false;
    review();
}

// Combo item data and the editor's patch always contain the US physical
// position. A new printed legend changes neither selection nor draft.
void SettingsDialog::setLegend(const QJsonObject &labels) {
    if (labels.keys() != baseLabels.keys()) return;
    QSet<QString> seen;
    for (auto value : labels) {
        const auto glyph = value.toString();
        if (glyph.isEmpty() || glyph.size() > 16 || seen.contains(glyph)) return;
        seen.insert(glyph);
    }
    auto printed = [&labels](const QString &key) {
        if (key == "PageUp") return QString("Page Up");
        if (key == "PageDown") return QString("Page Down");
        if (key == "Delete") return QString("Backspace");
        if (key == "Return") return QString("Enter");
        return labels.value(key).toString(key);
    };
    for (auto box : keyChoices) {
        const QSignalBlocker block(box);
        for (int i = 0; i < box->count(); ++i)
            box->setItemText(i, printed(box->itemData(i).toString()));
    }
    exactHelp->setText(QString("Aim at the exact grid position. Press %1 for a nearby suggestion when you want one.")
                       .arg(printed("C")));
    actionHelp->setText("Hold an action key to adjust the target with the arrows. "
                        "Release to act, or press Escape to cancel. Backspace goes back a step.");
    nudgeDirections->setText(QString("Also use %1 %2 %3 %4 while holding Space or another action key")
                             .arg(printed("W"), printed("A"), printed("S"), printed("D")).replace("&", "&&"));
    preview->setLegend(labels);
}

QVBoxLayout *SettingsDialog::pane(const QString &title, const QString &icon, const QString &description) {
    auto item = new QListWidgetItem(QIcon::fromTheme(icon), title, sections);
    item->setSizeHint({0, 42});
    item->setToolTip(QString("%1   Ctrl+%2").arg(title).arg(sections->count()));
    auto scroll = new QScrollArea;
    scroll->setFrameShape(QFrame::NoFrame);
    scroll->setWidgetResizable(true);
    scroll->setAccessibleName(title);
    auto page = new QWidget;
    auto layout = new QVBoxLayout(page);
    layout->setContentsMargins(4, 2, 12, 8);
    layout->setSpacing(14);
    auto heading = new QLabel(title);
    auto font = heading->font();
    font.setBold(true);
    font.setPointSizeF(font.pointSizeF() * 1.45);
    heading->setFont(font);
    layout->addWidget(heading);
    auto help = new QLabel(description);
    help->setWordWrap(true);
    layout->addWidget(help);
    scroll->setWidget(page);
    panes->addWidget(scroll);
    return layout;
}

void SettingsDialog::bind(const QString &path, std::function<void(QJsonValue)> setValue) {
    QJsonValue value(config);
    for (const auto &key : path.split('.')) value = value.toObject().value(key);
    if (value.isUndefined()) value = QJsonValue::Null;
    saved[path] = value;
    restore[path] = setValue;
    setValue(value);
}

void SettingsDialog::change(const QString &path, const QJsonValue &value) {
    if (loading) return;
    if (saved[path] == value) patch.remove(path);
    else patch[path] = value;
    review();
}

QJsonObject SettingsDialog::call(const char *changes) {
    char *reply = update(editor, changes);
    const auto object = reply ? QJsonDocument::fromJson(reply).object() : QJsonObject{};
    std::free(reply);
    return object;
}

void SettingsDialog::message(const QString &text, bool error) {
    status->setText(text);
    status->setAccessibleDescription(text);
    auto font = status->font();
    font.setWeight(error ? QFont::DemiBold : QFont::Normal);
    status->setFont(font);
}

void SettingsDialog::review() {
    if (loading) return;
    const auto reply = call(QJsonDocument(patch).toJson(QJsonDocument::Compact).constData());
    sync(reply, false);
}

void SettingsDialog::history(bool forward) {
    if (loading || !patch.isEmpty()) return;
    const auto reply = call(forward ? "redo" : "undo");
    sync(reply, true);
    if (!reply.contains("error")) message(forward ? "Change redone." : "Change undone.");
}

void SettingsDialog::sync(const QJsonObject &reply, bool reload) {
    const auto theme = reply["theme"].toObject();
    const bool changed = !patch.isEmpty();
    if (theme.isEmpty()) {
        undo->setEnabled(false);
        redo->setEnabled(false);
        replay->setEnabled(false);
        cancel->setVisible(changed);
        configurationFiles->setState(savedFile, changed);
        updateColorway();
        message(reply["error"].toString("Check the current settings."), true);
        return;
    }
    // Successful edits already live on disk. Reflect the validated values
    // without interrupting typing or generating another change.
    loading = true;
    for (const auto &[key, reset] : restore) {
        QJsonValue value(reply["config"]);
        for (const auto &part : key.split('.')) value = value.toObject().value(part);
        if (reload || value != (patch.contains(key) ? patch.value(key) : saved.value(key))) reset(value);
        saved[key] = value;
    }
    patch = {};
    loading = false;
    savedFile = reply["savedFile"].toBool();
    undo->setEnabled(reply["undo"].toBool());
    redo->setEnabled(reply["redo"].toBool());
    cancel->hide();
    configurationFiles->setState(savedFile, false);
    updateColorway();
    const auto shown = highContrast->isChecked() ? reply["highContrast"].toObject(theme) : theme;
    preview->refresh(shown, saved["grid.keys"].toArray());
    replay->setEnabled(shown["duration"].toInt() > 0);
    replay->setToolTip(shown["reducedMotion"].toBool() ? "Animations are disabled in Plasma."
                       : "Preview the grid opening with your settings.");
    message(changed ? "Saved. Undo with Ctrl+Z. Close Settings to use your shortcuts."
                    : "Changes save automatically. Close Settings to use your shortcuts.");
}

void SettingsDialog::resetDraft() {
    loading = true;
    for (const auto &[key, reset] : restore) reset(saved[key]);
    loading = false;
    patch = {};
    review();
    message("Settings changes discarded.");
}

void SettingsDialog::useDefaults(const std::function<bool(const QString &)> &includes) {
    loading = true;
    for (const auto &[path, setValue] : restore) {
        if (!includes(path)) continue;
        QJsonValue value(defaults);
        for (const auto &part : path.split('.')) value = value.toObject().value(part);
        setValue(value);
        if (value == saved.value(path)) patch.remove(path);
        else patch[path] = value;
    }
    loading = false;
    review();
}

void SettingsDialog::keyPressEvent(QKeyEvent *event) {
    if (event->key() == Qt::Key_Escape && !patch.isEmpty()) {
        resetDraft();
        return;
    }
    QDialog::keyPressEvent(event);
}

void SettingsDialog::reject() {
    if (!patch.isEmpty()) {
        QMessageBox ask(QMessageBox::Question, "Arpino Settings", "Discard the changes that could not be saved?",
                        QMessageBox::Discard, this);
        auto keep = ask.addButton("Keep Editing", QMessageBox::RejectRole);
        ask.setDefaultButton(keep);
        ask.setEscapeButton(keep);
        ask.exec();
        if (ask.clickedButton() != ask.button(QMessageBox::Discard)) return;
    }
    QDialog::reject();
}

extern "C" int arpino_settings_run(int argc, char **argv, const char *initial,
                                   ArpinoSettingsUpdate update,
                                   ArpinoSettingsFiles files, void *editor, ArpinoLoginUpdate login) {
    QApplication app(argc, argv);
    QApplication::setApplicationName("Arpino Settings");
    QApplication::setDesktopFileName("works.merisi.arpino");
    const auto request = QJsonDocument::fromJson(initial).object();
    if (request["recovery"].toBool() && files) {
        QDialog recovery;
        recovery.setWindowTitle("Restore Arpino Settings");
        auto layout = new QVBoxLayout(&recovery);
        layout->addWidget(new ConfigurationFiles(&recovery, files, editor, true));
        auto close = new QDialogButtonBox(QDialogButtonBox::Close);
        QObject::connect(close, &QDialogButtonBox::rejected, &recovery, &QDialog::reject);
        layout->addWidget(close);
        recovery.resize(490, recovery.sizeHint().height());
        recovery.show();
        return app.exec();
    }
    if (request.contains("error") || !update) {
        QMessageBox::warning(nullptr, "Arpino Settings", request["error"].toString());
        return 1;
    }
    SettingsDialog window(request, update, files, editor, login);
    // A tray-launched editor inherits a read-only packet socket. A standalone
    // editor never reads a terminal, pipe or unrelated stream.
    int type = 0;
    socklen_t length = sizeof type;
    if (argc == 3 && QString::fromLocal8Bit(argv[1]) == "--owner-pid" &&
        getsockopt(STDIN_FILENO, SOL_SOCKET, SO_TYPE, &type, &length) == 0 && type == SOCK_SEQPACKET) {
        auto updates = new QSocketNotifier(STDIN_FILENO, QSocketNotifier::Read, &window);
        auto readLegend = [updates, &window] {
            char data[8192];
            const auto count = recv(STDIN_FILENO, data, sizeof data, MSG_DONTWAIT | MSG_TRUNC);
            if (count < 0 && (errno == EINTR || errno == EAGAIN)) return;
            if (count <= 0 || count > ssize_t(sizeof data)) { updates->setEnabled(false); return; }
            window.setLegend(QJsonDocument::fromJson(QByteArray::fromRawData(data, count)).object());
        };
        QObject::connect(updates, &QSocketNotifier::activated, &window, readLegend);
        readLegend();
    }
    window.show();
    return app.exec();
}
