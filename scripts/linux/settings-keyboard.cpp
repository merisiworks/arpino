// Offscreen Qt focus and keyboard checks for the production Settings dialog.
// Each editor talks to the production Swift writer on a fresh disposable profile.
#include "Settings.hpp"
#include "Guide.hpp"
#include "Permissions.hpp"
#include "Preview.hpp"
#include <QApplication>
#include <QCheckBox>
#include <QComboBox>
#include <QToolButton>
#include <QTabWidget>
#include <QDialogButtonBox>
#include <QDir>
#include <QDoubleSpinBox>
#include <QFile>
#include <QFileDialog>
#include <QGroupBox>
#include <QJsonDocument>
#include <QLabel>
#include <QListWidget>
#include <QLineEdit>
#include <QMessageBox>
#include <QPlainTextEdit>
#include <QPushButton>
#include <QProgressBar>
#include <QProcess>
#include <QRadioButton>
#include <QScrollArea>
#include <QScrollBar>
#include <QStackedWidget>
#include <QTest>
#include <QTemporaryDir>
#include <QTimer>
#include <QTreeWidget>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <stdexcept>

static void require(bool ok, const char *reason) {
    if (!ok) throw std::runtime_error(reason);
}

static void checkMask() {
    for (int buckets : {0, 1}) {
        for (int columns = 1; columns <= 64; ++columns) {
            for (int rows : {1, 4, 7, 16, 31, 64}) {
                ArpinoGridOpening grid{70, 27, 763, 493, 0.035, columns, rows, 600, buckets, {}};
                double prior = 0;
                for (int step = 0; step < 100; ++step) {
                    ArpinoOpeningMask mask;
                    arpino_opening_mask(&mask, &grid, 917, 553, step / 100.);
                    int total = 0;
                    double visible = 0;
                    for (int i = 0; i < mask.count; ++i) {
                        auto a = mask.rects[i];
                        require(a.alpha >= 0.31 && a.alpha <= 1.000001, "invalid opening opacity");
                        QRect rect(a.x, a.y, a.width, a.height);
                        require(QRect(0, 0, 917, 553).contains(rect), "outside drawing");
                        for (int j = 0; j < i; ++j) {
                            auto b = mask.rects[j];
                            require(!rect.intersects(QRect(b.x, b.y, b.width, b.height)), "overlapping reveal regions");
                        }
                        total += a.width * a.height;
                        visible += a.width * a.height * a.alpha;
                    }
                    require(total == 917 * 553 && visible + 0.001 >= prior, "hole or dimming in reveal");
                    prior = visible;
                }
            }
        }
    }
    ArpinoOpeningMask mask;
    ArpinoGridOpening g{0, 0, 400, 400, 1, 16, 16, 700, 1, {}};
    arpino_opening_mask(&mask, &g, 400, 400, 0.09);
    require(mask.count == 16 && mask.rects[6].alpha > 0.8 && mask.rects[5].alpha < 0.4,
            "first bucket must be the upper-right of the central four");
    arpino_opening_mask(&mask, &g, 400, 400, 1);
    require(mask.count == 0, "mask after settling");
    g.columns = 65;
    arpino_opening_mask(&mask, &g, 400, 400, 0.5);
    require(mask.count == 0, "invalid geometry");
    std::puts("PASS   Opening mask coverage, order and opacity at 76,800 sampled frames");
}

struct Editor {
    static inline int startup = 0;
    static inline bool refuseLogin = false;
    static int login(int choice) {
        if (choice >= 0 && !refuseLogin) startup = choice;
        return startup;
    }
    static inline QString program;
    QProcess process;
    QJsonObject initial, saved, patch;
    bool savedFile = false;
    QString error;
    int saves = 0;
    Editor() {
        process.start(program, {"--settings-fixture"});
        initial = receive();
        saved = initial["config"].toObject();
        require(!saved.isEmpty(), "missing settings fixture");
    }
    ~Editor() {
        process.closeWriteChannel();
        process.waitForFinished(2000);
    }
    QJsonObject receive() {
        while (!process.canReadLine())
            require(process.waitForReadyRead(3000), "the Swift settings editor did not respond");
        return QJsonDocument::fromJson(process.readLine()).object();
    }
    QJsonValue value(const QString &path) const {
        QJsonValue result(saved);
        for (const auto &name : path.split('.')) result = result.toObject().value(name);
        return result;
    }
    QList<ArpinoFileOperation> fileCalls;
    QString argument;
    bool stale = false;
    static char *files(void *pointer, ArpinoFileOperation operation, const char *argument) {
        auto &editor = *static_cast<Editor *>(pointer);
        editor.fileCalls.append(operation);
        editor.argument = QString::fromUtf8(argument);
        if (operation == ARPINO_FILE_APPLY && editor.stale) return strdup(R"({"error":"Try again."})");
        if (operation == ARPINO_FILE_IMPORT || operation == ARPINO_FILE_RESTORE)
            return strdup(R"({"id":"review-id","profile":"macos","changes":[
                {"path":"appearance.hints","old":"false","new":"true"},
                {"path":"grid.keys","old":"[\"A\",\"B\"]","new":"[\"B\",\"A\"]"}]})");
        return strdup(R"({"ok":true})");
    }
    static char *update(void *pointer, const char *changes) {
        auto &editor = *static_cast<Editor *>(pointer);
        editor.process.write(QByteArray(changes) + "\n");
        auto reply = editor.receive();
        editor.error = reply["error"].toString();
        editor.patch = QJsonDocument::fromJson(changes).object();
        if (editor.error.isEmpty()) {
            if (editor.saved != reply["config"].toObject()) ++editor.saves;
            editor.saved = reply["config"].toObject();
            if (editor.savedFile) reply["savedFile"] = true;
        }
        return strdup(QJsonDocument(reply).toJson(QJsonDocument::Compact).constData());
    }
};

static QPushButton *fileButton(QDialog &window, const QString &name) {
    for (auto button : window.findChildren<QPushButton *>())
        if (button->accessibleName() == name) return button;
    throw std::runtime_error("missing file control");
}

static void checkPermissions(const QString &path) {
    // Process fixture in this same test binary. No real input or desktop APIs.
    QJsonArray rows;
    const QStringList titles{"Keyboard and pointer access", "Virtual input", "Wayland displays", "Pointer position",
                             "Lock screen and sleep", "Desktop tools", "Configuration"};
    const QStringList descriptions{"Can read 1 keyboard and 1 pointing device.",
                                   "Arpino can make its own mouse and keyboard (/dev/uinput).",
                                   "Two displays are available.", "KWin reports the pointer position.",
                                   "Arpino can follow session changes.", "Settings and Getting Started are present.",
                                   "Your saved settings are valid."};
    for (int i = 0; i < titles.size(); ++i)
        rows.append(QJsonObject{{"title", titles[i]}, {"ok", true}, {"detail", descriptions[i]}});
    auto report = [&](bool saved, int code, QJsonValue accessibility = QJsonValue::Undefined) {
        const auto data = QJsonDocument(QJsonObject{{"format", 1}, {"savedPointerActions", saved}, {"checks", rows},
                                                    {"desktopAccessibility", accessibility}});
        qputenv("ARPINO_FIXTURE_REPORT", data.toJson(QJsonDocument::Compact));
        qputenv("ARPINO_FIXTURE_EXIT", QByteArray::number(code));
    };
    report(false, 0, false);
    PermissionsDialog window(QApplication::applicationFilePath());
    window.show();
    auto shows = [&](const QString &text) {
        for (auto label : window.findChildren<QLabel *>())
            if (label->isVisible() && label->text().contains(text)) return true;
        return false;
    };
    auto ready = [&] { return shows("All access checks passed"); };
    auto refresh = window.findChild<QDialogButtonBox *>()->button(QDialogButtonBox::Close);
    for (auto button : window.findChildren<QPushButton *>())
        if (button->text() == "Check Again") refresh = button;
    require(QTest::qWaitFor(ready, 3000) && shows("starts in preview") && refresh->isEnabled(), "passive checks");
    require(shows("Desktop accessibility is off") && shows("Firefox"), "optional discovery advice");
    if (!path.isEmpty()) require(window.grab().save(path + "-ready.png"), "permission picture");
    report(false, 0, true);
    QTest::keyClick(refresh, Qt::Key_Space);
    require(QTest::qWaitFor([&] { return ready() && shows("Desktop accessibility is on"); }, 3000),
            "desktop status did not refresh");
    rows[0] = QJsonObject{{"title", titles[0]}, {"ok", false},
                          {"detail", "No supported keyboard is readable. Connect a keyboard and check your access to /dev/input."}};
    report(true, 1);
    QTest::keyClick(refresh, Qt::Key_Space);
    require(!refresh->isEnabled() && !shows("starts in preview"), "refresh kept the old result");
    require(QTest::qWaitFor([&] { return shows("One check needs attention"); }, 3000) &&
            shows("No supported keyboard") && shows("can move and click"), "did not show failed check");
    require(shows("Desktop accessibility is unavailable"), "absent optional status was treated as off");
    window.resize(460, 400);
    QApplication::processEvents();
    auto scroll = window.findChild<QScrollArea *>();
    require(scroll && !scroll->horizontalScrollBar()->isVisible() && scroll->verticalScrollBar()->isVisible(),
            "permission results failed to wrap");
    if (!path.isEmpty()) require(window.grab().save(path + "-blocked.png"), "permission problem picture");
    for (int test : {0, 1, 2}) {
        if (test == 0) report(false, 0); // Exit code disagrees with a failed row.
        if (test == 1) qputenv("ARPINO_FIXTURE_REPORT", "{broken");
        if (test == 2) qputenv("ARPINO_FIXTURE_REPORT", QByteArray(17000, 'a'));
        QTest::keyClick(refresh, Qt::Key_Space);
        require(QTest::qWaitFor([&] { return shows("Could not complete"); }, 3000) && refresh->isEnabled() &&
                !shows("can move and click") && !shows("No supported keyboard"), "unsafe diagnostic result");
    }
    qunsetenv("ARPINO_FIXTURE_REPORT");
    qunsetenv("ARPINO_FIXTURE_EXIT");
    QTest::keyClick(&window, Qt::Key_Escape);
    require(!window.isVisible(), "permission window remained open");
    std::puts("PASS   Check Permissions, refresh, compact layout and rejected incomplete or mismatched replies");
}

static void checkFiles(QJsonObject initial) {
    QTemporaryDir directory;
    const auto fileName = directory.filePath("A layout with spaces.json");
    QFile file(fileName);
    require(directory.isValid() && file.open(QIODevice::WriteOnly), "could not create file fixture");
    file.close();
    Editor editor;
    editor.savedFile = true;
    initial["savedFile"] = true;
    SettingsDialog window(initial, Editor::update, Editor::files, &editor);
    window.show();
    QApplication::processEvents();
    auto choose = [&](const QString &name, bool approve) {
        editor.fileCalls.clear();
        auto button = fileButton(window, name);
        require(button->isEnabled(), "unavailable file operation");
        bool picked = false, reviewed = false, safeDefault = false, detailsMatch = false;
        QTimer driver;
        QObject::connect(&driver, &QTimer::timeout, &window, [&] {
            auto modal = qobject_cast<QDialog *>(QApplication::activeModalWidget());
            if (!modal) return;
            if (auto picker = qobject_cast<QFileDialog *>(modal); picker && !picked) {
                picked = true;
                picker->findChild<QLineEdit *>("fileNameEdit")->setText(fileName);
                modal->accept();
            } else if (modal->objectName() == "configurationReview" && !reviewed) {
                reviewed = true;
                auto apply = modal->findChild<QPushButton *>("applyReview");
                auto cancel = modal->findChild<QDialogButtonBox *>()->button(QDialogButtonBox::Cancel);
                safeDefault = cancel->isDefault() && !apply->isDefault() && cancel->hasFocus();
                auto table = modal->findChild<QTreeWidget *>();
                table->setFocus();
                QTest::keyClick(table, Qt::Key_Down);
                const auto details = modal->findChild<QPlainTextEdit *>("changeDetails")->toPlainText();
                detailsMatch = details.contains("grid.keys") && details.contains(R"(["B","A"])");
                if (approve) QTest::keyClick(apply, Qt::Key_Space);
                else QTest::keyClick(cancel, Qt::Key_Return);
            } else modal->reject();
        });
        driver.start(20);
        QTest::keyClick(button, Qt::Key_Space);
        driver.stop();
        require(picked && !editor.fileCalls.isEmpty(), "picker did not reach the editor");
        if (name.startsWith("Export")) {
            require(!reviewed && editor.fileCalls == QList{ARPINO_FILE_EXPORT} && editor.argument == fileName,
                    "unexpected export path or call");
        } else {
            require(reviewed, "missing review");
            require(safeDefault, "review must default to Cancel");
            require(detailsMatch, "incomplete review details");
            auto operation = name.startsWith("Import") ? ARPINO_FILE_IMPORT : ARPINO_FILE_RESTORE;
            require(editor.fileCalls == QList{operation, approve ? ARPINO_FILE_APPLY : ARPINO_FILE_CANCEL},
                    "unexpected review operation");
            require(!approve || editor.argument == "review-id", "applied a different review");
        }
    };
    choose("Export Configuration", false);
    choose("Import Configuration", false);
    require(window.isVisible(), "cancelling closed the editor");
    editor.stale = true;
    choose("Restore Exported Configuration", true);
    require(window.isVisible() && window.findChild<QLabel *>("filesStatus")->text() == "Try again.",
            "failed restore closed the editor or lost its error");
    editor.stale = false;
    choose("Import Configuration", true);
    require(!window.isVisible() && !editor.saves, "successful import kept stale controls");
    std::puts("PASS   File picker, review navigation, safe default, stale restore and approved import");
}

static void checkActionKeys(QJsonObject initial) {
    Editor editor;
    SettingsDialog window(initial, Editor::update, Editor::files, &editor);
    window.show();
    QApplication::processEvents();
    auto sections = window.findChild<QListWidget *>("sections");
    auto recommended = window.findChild<QPushButton *>("recommendedActions");
    auto drag = window.findChild<QComboBox *>("dragKey");
    auto single = window.findChild<QComboBox *>("actions.click");
    auto right = window.findChild<QComboBox *>("actions.rightClick");
    auto undo = window.findChild<QPushButton *>("undo");
    auto discard = window.findChild<QPushButton *>("cancelDraft");
    auto clickRecord = window.findChild<QPushButton *>("actions.click.record");
    auto dragRecord = window.findChild<QPushButton *>("dragKey.record");
    sections->setCurrentRow(2);
    require(drag && single && right && recommended && undo && clickRecord && dragRecord &&
            right->currentData() == "N" && !undo->isEnabled(), "missing public action controls");
    clickRecord->click();
    QKeyEvent chord(QEvent::KeyPress, Qt::Key_I, Qt::ControlModifier, 31, 0, 0);
    QApplication::sendEvent(clickRecord, &chord);
    require(!clickRecord->isChecked() && single->currentText() == "Space", "accepted a modified click key");
    clickRecord->click();
    QKeyEvent key(QEvent::KeyPress, Qt::Key_I, Qt::NoModifier, 31, 0, 0);
    QApplication::sendEvent(clickRecord, &key);
    require(editor.value("actions.click") == "I" && undo->isEnabled(), "physical click key was not saved");
    right->setCurrentText("I");
    require(editor.value("actions.rightClick") == "N" && !editor.error.isEmpty() &&
            discard->isVisible() && !undo->isEnabled(), "conflict reached the file");
    single->setCurrentText("N");
    require(editor.value("actions.click") == "N" && editor.value("actions.rightClick") == "I" &&
            editor.saves == 2, "a corrected swap was not one edit");
    recommended->click();
    require(editor.value("actions.rightClick") == "N" && editor.value("actions.click") == "Space",
            "recommended action layout");
    dragRecord->click();
    QApplication::sendEvent(dragRecord, &key);
    require(editor.value("drag.key") == "I" && !dragRecord->isChecked(), "recorded drag key");
    sections->setCurrentRow(1);
    auto quick = window.findChild<QComboBox *>("shortcuts.quickMode");
    auto free = window.findChild<QComboBox *>("shortcuts.freeMode");
    require(quick && free && free->currentData() == "off", "optional opening");
    quick->setCurrentIndex(quick->findData("off"));
    free->setCurrentIndex(free->findData("doubleTap rightShift"));
    require(editor.value("shortcuts.quickMode").isNull() && editor.value("shortcuts.freeMode") == "doubleTap rightShift",
            "optional shortcut settings");
    window.findChild<QPushButton *>("defaultOpenings")->click();
    require(editor.value("shortcuts.freeMode").isNull() && editor.value("shortcuts.quickMode") == "tap rightOption" &&
            editor.value("drag.key") == "I", "opening reset changed another key");
    window.close();
    std::puts("PASS   Action and drag recording, conflict correction, right-click, optional openings and group reset");
}

static void checkLegends(QJsonObject initial) {
    const QJsonObject us{{"A", "A"}, {"Q", "Q"}, {"W", "W"}, {"Z", "Z"}, {"Semicolon", ";"}};
    const QJsonObject french{{"A", "Q"}, {"Q", "A"}, {"W", "Z"}, {"Z", "W"}, {"Semicolon", "M"}};
    initial["keyLabels"] = us;
    Editor editor;
    SettingsDialog window(initial, Editor::update, Editor::files, &editor);
    window.show();
    auto sections = window.findChild<QListWidget *>("sections");
    auto grid = window.findChild<QComboBox *>("gridKey0");
    auto click = window.findChild<QComboBox *>("actions.doubleClick");
    auto up = window.findChild<QComboBox *>("freeMode.keys.up");
    auto nudge = window.findChild<QCheckBox *>("nudge.wasd");
    auto undo = window.findChild<QPushButton *>("undo");
    auto preview = window.findChild<QWidget *>("gridPreview");
    sections->setCurrentRow(6);
    QApplication::processEvents();
    const auto before = preview->grab().toImage();
    window.setLegend(french);
    require(grid->currentText() == "Q" && click->currentText() == "W" && up->currentText() == "Z" &&
            nudge->text().contains("Z Q S D") && !undo->isEnabled() && editor.patch.isEmpty(),
            "legend changed a binding or missed a key");
    require(before != preview->grab().toImage(), "draft preview did not update its labels");
    sections->setCurrentRow(3);
    grid->setCurrentText("S");
    const auto matrix = editor.patch["grid.keys"].toArray();
    require(matrix.at(0).toArray().at(1) == "A" && window.findChild<QComboBox *>("gridKey1")->currentText() == "Q",
            "grid stored the printed letter");
    sections->setCurrentRow(2);
    auto record = window.findChild<QPushButton *>("actions.click.record");
    record->click();
    QKeyEvent physical(QEvent::KeyPress, Qt::Key_Q, Qt::NoModifier, 38, 0, 0);
    QApplication::sendEvent(record, &physical);
    require(window.findChild<QComboBox *>("actions.click")->currentText() == "Q" &&
            editor.patch["actions.click"] == "A",
            "recorded the glyph instead of the physical position");
    const auto draft = editor.patch;
    auto invalid = french;
    invalid["W"] = "Q";
    window.setLegend(invalid);
    require(up->currentText() == "Z", "ambiguous keycaps were accepted");
    window.setLegend(us);
    require(editor.patch == draft && !editor.error.isEmpty() && up->currentText() == "W" &&
            window.findChild<QComboBox *>("gridKey1")->currentText() == "A", "lost draft on layout change");
    window.findChild<QPushButton *>("cancelDraft")->click();
    window.close();
    std::puts("PASS   Printed keys, grid preview, physical recording and draft survive live layout changes");
}

static void run(const QJsonObject &initial, const QSize &size, const QString &path) {
    Editor editor;
    Editor::startup = 0;
    Editor::refuseLogin = false;
    SettingsDialog window(initial, Editor::update, Editor::files, &editor, Editor::login);
    window.resize(size);
    window.show();
    QApplication::processEvents();
    auto sections = window.findChild<QListWidget *>("sections");
    auto stack = window.findChild<QStackedWidget *>();
    auto undo = window.findChild<QPushButton *>("undo");
    auto hints = window.findChild<QCheckBox *>("hints");
    require(sections && stack && undo && hints && !undo->isEnabled(), "missing initial controls");
    require(stack->count() == 7 && sections->currentItem()->text() == "General", "missing General pane");
    auto discovery = window.findChild<QCheckBox *>("desktopAccessibility");
    require(discovery && discovery->isVisible() && !discovery->isEnabled() &&
            discovery->accessibleDescription().contains("unavailable"), "desktop switch without a session bus");
    auto importButton = fileButton(window, "Import Configuration");
    auto copy = fileButton(window, "Export Configuration");
    auto restore = fileButton(window, "Restore Exported Configuration");
    auto folder = fileButton(window, "Open Settings Folder");
    require(importButton->isEnabled() && restore->isEnabled() && copy->isEnabled() &&
            !folder->isEnabled(), "initial file permissions");
    if (size.height() >= 600) {
        const auto bottom = restore->mapTo(stack, restore->rect().bottomRight()).y();
        require(bottom < stack->height(), "hidden file buttons in General");
    }
    require(window.size() == size, "a pane grew the window past its requested size");
    for (int i = 0; i < stack->count(); ++i) {
        sections->setFocus();
        QTest::keyClick(sections, Qt::Key(Qt::Key_1 + i), Qt::ControlModifier);
        QApplication::processEvents();
        require(stack->currentIndex() == i && sections->currentRow() == i, "pane shortcut");
        auto scroll = qobject_cast<QScrollArea *>(stack->currentWidget());
        require(scroll && !scroll->horizontalScrollBar()->isVisible(), "horizontal clipping");
        if (!path.isEmpty()) require(window.grab().save(path + "-" + QString::number(i) + ".png"), "picture");
        bool entered = false;
        for (int n = 0; n < 64; ++n) {
            auto focus = QApplication::focusWidget();
            require(focus && focus->isVisible(), "lost focus");
            if (stack->isAncestorOf(focus)) {
                require(stack->currentWidget()->isAncestorOf(focus) || stack->currentWidget() == focus,
                        "Tab reached an inactive pane");
                entered = true;
            }
            QTest::keyClick(focus, Qt::Key_Tab);
            if (QApplication::focusWidget() == sections) break;
        }
        require(entered && QApplication::focusWidget() == sections, "incomplete keyboard cycle");
        QTest::keyClick(sections, Qt::Key_Backtab, Qt::ShiftModifier);
        require(QApplication::focusWidget()->isVisible(), "lost focus on Shift-Tab");
    }
    sections->setCurrentRow(0);
    auto login = window.findChild<QCheckBox *>("openAtLogin");
    require(login && login->isEnabled() && !login->isChecked(), "login defaults");
    QTest::keyClick(login, Qt::Key_Space);
    require(login->isChecked() && Editor::startup == 1 && !undo->isEnabled(), "login did not save separately");
    Editor::refuseLogin = true;
    QTest::keyClick(login, Qt::Key_Space);
    require(login->isChecked() && login->accessibleDescription().contains("Could not change"),
            "login setting ignored readback");
    Editor::startup = -1;
    QTest::keyClick(login, Qt::Key_Space);
    require(!login->isEnabled() && !login->isChecked() && !undo->isEnabled(),
            "external startup item was adopted");
    auto guided = window.findChild<QRadioButton *>("guided");
    auto exact = window.findChild<QRadioButton *>("exact");
    auto automatic = window.findChild<QCheckBox *>("automaticMove");
    require(guided && guided->isChecked() && exact && automatic && automatic->isChecked(), "guidance defaults");
    QTest::keyClick(automatic, Qt::Key_Space);
    QTest::keyClick(exact, Qt::Key_Space);
    require(editor.value("controls.guided") == false && editor.value("controls.moveToOnlyControl") == false &&
            !automatic->isEnabled() && editor.saves == 2, "immediate targeting choice");
    QTest::keyClick(sections, Qt::Key_Z, Qt::ControlModifier);
    require(guided->isChecked() && !automatic->isChecked() && automatic->isEnabled(), "undo lost move preference");
    auto redo = window.findChild<QPushButton *>("redo");
    require(redo->isEnabled() && undo->isEnabled(), "history was not enabled");
    redo->click();
    require(exact->isChecked() && !automatic->isEnabled(), "redo lost guidance");
    QTest::keyClick(guided, Qt::Key_Space);
    require(automatic->isEnabled() && !automatic->isChecked() && !redo->isEnabled(), "lost highlight-only choice");
    auto enlarge = window.findChild<QCheckBox *>("enlargeSquare");
    auto zoom = window.findChild<QDoubleSpinBox *>("loupe.magnification");
    require(enlarge && !enlarge->isChecked() && zoom && !zoom->isEnabled() &&
            zoom->minimum() == 1.1 && zoom->maximum() == 2.5 && zoom->value() == 1.5, "loupe defaults");
    QTest::keyClick(enlarge, Qt::Key_Space);
    require(editor.value("loupe.enabled") == true && zoom->isEnabled(), "loupe toggle");
    QTest::keyClick(zoom, Qt::Key_Up);
    require(editor.value("loupe.magnification") == 1.6, "loupe step");
    undo->click();
    require(zoom->isEnabled() && zoom->value() == 1.5, "undo lost magnification");
    undo->click();
    require(!enlarge->isChecked() && !zoom->isEnabled(), "undo left loupe enabled");
    sections->setCurrentRow(6);
    auto colorway = window.findChild<QToolButton *>("colorway-Terminal");
    auto original = window.findChild<QToolButton *>("colorway-Arpino");
    auto contrast = window.findChild<QCheckBox *>("contrastPreview");
    require(colorway && contrast && original && original->isChecked(), "missing default colorway");
    const int countBefore = editor.saves;
    QTest::keyClick(contrast, Qt::Key_Space);
    require(contrast->isChecked() && editor.saves == countBefore, "preview edited the file");
    QTest::keyClick(colorway, Qt::Key_Space);
    require(colorway->isChecked() && !original->isChecked() && editor.saves == countBefore + 1 &&
            editor.value("appearance.colorway") == "terminal" &&
            editor.patch.contains("appearance.highContrast.colors.selection") &&
            !editor.patch.contains("appearance.opacity"), "colorway did not set both palettes");
    undo->click();
    require(original->isChecked() && redo->isEnabled(), "undo left draft colors");
    QTest::keyClick(contrast, Qt::Key_Space);
    auto glow = window.findChild<QCheckBox *>("edgeGlow");
    auto animations = window.findChild<QCheckBox *>("uiAnimations");
    auto replay = window.findChild<QPushButton *>("replayOpening");
    require(animations && replay && animations->isChecked() && replay->isEnabled(), "opening defaults");
    auto preview = window.findChild<QWidget *>("gridPreview");
    require(preview && preview->isVisible(), "missing grid preview");
    QApplication::processEvents();
    const auto still = preview->grab().toImage();
    QTest::keyClick(replay, Qt::Key_Space);
    QTest::qWait(60);
    const auto expanding = preview->grab().toImage();
    require(expanding != still, "preview opening did not play");
    QTest::qWait(170);
    require(preview->grab().toImage() == still && redo->isEnabled(), "replay failed to settle or saved");
    QTest::keyClick(animations, Qt::Key_Space);
    require(!replay->isEnabled() && editor.value("appearance.animations") == false, "replay still enabled");
    require(glow && glow->isChecked(), "expected default grid glow");
    QTest::keyClick(glow, Qt::Key_Space);
    QTest::keyClick(hints, Qt::Key_Space);
    require(!hints->isChecked() && editor.value("appearance.hints") == false, "hints not saved");
    window.findChild<QPushButton *>("defaultAppearance")->click();
    require(animations->isChecked() && replay->isEnabled() && hints->isChecked() && glow->isChecked(), "reset appearance");
    QTest::keyClick(hints, Qt::Key_Space);
    require(importButton->isEnabled() && restore->isEnabled() && copy->isEnabled() && folder->isEnabled(), "saved file still disabled");
    sections->setCurrentRow(4);
    auto hold = window.findChild<QDoubleSpinBox *>("nudge.holdMilliseconds");
    auto step = window.findChild<QDoubleSpinBox *>("nudge.step");
    auto wasd = window.findChild<QCheckBox *>("nudge.wasd");
    auto speed = window.findChild<QDoubleSpinBox *>("freeMode.speed");
    require(hold && step && wasd && speed && hold->value() == 180 && step->value() == 1 && !wasd->isChecked(),
            "Nudge defaults");
    QTest::keyClick(hold, Qt::Key_Up);
    QTest::keyClick(step, Qt::Key_Up);
    QTest::keyClick(speed, Qt::Key_Up);
    QTest::keyClick(wasd, Qt::Key_Space);
    require(editor.value(hold->objectName()) == 190 && editor.value(step->objectName()) == 2 &&
            editor.value(wasd->objectName()) == true, "nudge settings did not save");
    QTest::keyClick(window.findChild<QPushButton *>("defaultNudge"), Qt::Key_Space);
    require(hold->value() == 180 && step->value() == 1 && !wasd->isChecked() &&
            editor.value(speed->objectName()) == 650, "nudge reset affected movement");
    sections->setCurrentRow(5);
    auto tabs = window.findChild<QTabWidget *>("freeGroups");
    require(tabs && tabs->count() == 4 && tabs->isVisible(), "free key groups");
    int count = 0;
    const auto freeKeys = initial["defaults"].toObject()["freeMode"].toObject()["keys"].toObject();
    for (auto it = freeKeys.begin(); it != freeKeys.end(); ++it) {
        auto field = tabs->findChild<QComboBox *>("freeMode.keys." + it.key());
        require(field && field->currentData().toString() == it.value().toString(), "missing Free Mode key");
        ++count;
    }
    require(count == 17, "incomplete held keys");
    auto up = tabs->findChild<QComboBox *>("freeMode.keys.up");
    auto record = tabs->findChild<QPushButton *>("freeMode.keys.up.record");
    record->setFocus();
    QTest::keyClick(record, Qt::Key_Space);
    QKeyEvent chord(QEvent::KeyPress, Qt::Key_I, Qt::ControlModifier, 31, 0, 0, "i");
    QApplication::sendEvent(record, &chord);
    require(!record->isChecked() && editor.value("freeMode.keys.up") == "W" && up->currentText() == "W", "accepted a modified key");
    QTest::keyClick(record, Qt::Key_Space);
    QKeyEvent held(QEvent::KeyPress, Qt::Key_I, Qt::NoModifier, 31, 0, 0, "i");
    QApplication::sendEvent(record, &held);
    require(up->currentText() == "I" && editor.patch["freeMode.keys.up"] == "I", "lost recorded key");
    QTest::keyClick(record, Qt::Key_Space);
    for (int i = 1; i < tabs->count(); ++i) {
        tabs->setCurrentIndex(i);
        QApplication::processEvents();
        require(!record->isChecked() && !record->isVisible(), "hidden recorder still active");
    }
    auto forward = tabs->findChild<QComboBox *>("freeMode.keys.forwardButton");
    forward->setCurrentText("O");
    require(editor.value("freeMode.keys.forwardButton") == "O" && editor.value("freeMode.keys.up") == "I", "mouse binding");
    window.findChild<QPushButton *>("defaultFreeKeys")->click();
    require(up->currentText() == "W" && forward->currentText() == "F" && !hints->isChecked(), "Free Mode reset changed other settings");

    sections->setCurrentRow(1);
    auto opening = window.findChild<QComboBox *>("shortcuts.grid");
    opening->setCurrentIndex(4);
    QPushButton *recorder = nullptr;
    for (auto button : window.findChildren<QPushButton *>())
        if (button->accessibleName() == "Record Display shortcut") recorder = button;
    require(recorder && recorder->isVisible(), "no recorder");
    recorder->setFocus();
    QTest::keyClick(recorder, Qt::Key_Space);
    require(recorder->isChecked(), "recording did not start");
    QTest::keyClick(recorder, Qt::Key_Escape);
    require(!recorder->isChecked() && undo->isEnabled(), "recorder swallowed draft");
    QTest::keyClick(recorder, Qt::Key_Space);
    QKeyEvent physical(QEvent::KeyPress, Qt::Key_Q, Qt::ControlModifier | Qt::AltModifier,
                       38, 0, 0, "q"); // French Q printed on physical A
    QApplication::sendEvent(recorder, &physical);
    require(editor.value("shortcuts.grid") == "control+option+A", "recorder used a logical letter");
    QTest::keyClick(recorder, Qt::Key_Space);
    sections->setCurrentRow(3);
    require(!recorder->isChecked() && !recorder->isVisible(), "inactive recorder kept focus");
    auto first = window.findChild<QComboBox *>("gridKey0");
    first->setCurrentText("S");
    require(window.findChild<QComboBox *>("gridKey1")->currentText() == "A", "grid swap failed");
    window.findChild<QPushButton *>("defaultGrid")->click();
    require(first->currentText() == "A" && editor.value("grid.keys") == initial["defaults"].toObject()["grid"].toObject()["keys"], "default grid");
    first->setCurrentText("I");
    require(editor.value("grid.keys").toArray().first().toArray().first() == "I", "chosen grid position");
    first->setCurrentText("N");
    require(!editor.error.isEmpty() && !undo->isEnabled() && !importButton->isEnabled() &&
            !restore->isEnabled() && !copy->isEnabled(), "invalid draft permitted a write or import");
    QTimer::singleShot(0, [] {
        auto question = qobject_cast<QMessageBox *>(QApplication::activeModalWidget());
        if (question) QTest::keyClick(question, Qt::Key_Return);
    });
    window.close();
    require(window.isVisible() && !undo->isEnabled() && !editor.error.isEmpty(), "Return discarded or saved a draft");
    QTest::keyClick(&window, Qt::Key_Escape);
    require(first->currentText() == "I" && undo->isEnabled() && editor.error.isEmpty(), "grid cancellation failed");
    QTest::keyClick(&window, Qt::Key_Escape);
    require(!window.isVisible(), "Escape failed to close");
}

static void checkGuide(const QString &prefix) {
    GettingStarted guide(QApplication::applicationFilePath());
    guide.show();
    guide.activateWindow();
    QTest::qWait(20);
    auto button = guide.findChild<QPushButton *>("practice");
    auto title = guide.findChild<QLabel *>("guideTitle");
    auto text = guide.findChild<QLabel *>("instructions");
    auto hint = guide.findChild<QLabel *>("practiceHint");
    auto next = guide.findChild<QPushButton *>("guideNext");
    require(button && title && text && hint && next && guide.isActiveWindow(), "guide has no target or focus");
    auto status = QJsonObject{{"event", "status"}, {"status", "Arpino is ready."}, {"actions", false},
                              {"availability", "ready"},
                              {"display", "Tap Right Ctrl twice"}, {"quick", "Tap Right Alt"}, {"confirm", "Space"}};
    auto discovery = guide.findChild<QPushButton *>("desktopAccessibility");
    auto progress = guide.findChild<QProgressBar *>();
    auto back = guide.findChild<QPushButton *>("guideBack");
    auto skip = guide.findChild<QPushButton *>("guideSkip");
    require(discovery && progress && back && skip, "missing guide navigation");
    guide.receive(status);
    guide.receive({{"event", "grid"}});
    QApplication::processEvents();
    require(title->text() == "Find buttons and links" && !button->isVisible() &&
            !discovery->isEnabled() && discovery->accessibleDescription().contains("unavailable") &&
            progress->value() == 1 && progress->maximum() == 6 && !back->isEnabled() &&
            next->isEnabled() && !next->isDefault(), "guide requires desktop accessibility");
    if (!prefix.isEmpty()) require(guide.grab().save(prefix + "-discovery.png"), "guide discovery image");
    QTest::keyClick(skip, Qt::Key_Space);
    require(progress->value() == 6 && skip->text() == "Start again", "cannot skip discovery with the guide");
    QTest::keyClick(back, Qt::Key_Space);
    require(progress->value() == 1 && skip->text() == "Skip guide", "lost discovery after skipping");
    QTest::keyClick(skip, Qt::Key_Space);
    QTest::keyClick(skip, Qt::Key_Space);
    require(progress->value() == 1 && !button->isVisible(), "start again missed discovery");
    QTest::keyClick(next, Qt::Key_Space);
    require(progress->value() == 2 && button->isVisible() && back->isEnabled() &&
            text->text().contains("Tap Right Ctrl twice"), "ignored custom opening");
    QTest::keyClick(back, Qt::Key_Space);
    require(progress->value() == 1 && !button->isVisible(), "cannot go back to discovery");
    QTest::keyClick(next, Qt::Key_Space);
    auto save = [&](const char *phase) {
        QApplication::processEvents();
        require(guide.rect().contains(button->geometry()) && !button->geometry().intersects(hint->geometry()),
                "practice target clipped");
        if (!prefix.isEmpty()) require(guide.grab().save(prefix + "-" + phase + ".png"), "guide image");
    };
    save("open");
    auto access = guide.findChild<QPushButton *>("guidePermissions");
    require(access && access->isVisible() && guide.rect().contains(access->geometry()), "guide permissions button");
    for (const auto &[reason, heading] : std::initializer_list<std::pair<QString, QString>>{
             {"access", "Check desktop access"}, {"paused", "Arpino is paused"},
             {"editing", "Finish in Settings"}, {"waiting", "Waiting for the grid"}}) {
        auto blocked = status;
        blocked["availability"] = reason;
        blocked["status"] = reason == "access"
            ? "Arpino could not create its virtual keyboard and mouse. Check access to /dev/uinput."
            : "Arpino is not listening.";
        guide.receive(blocked);
        guide.receive({{"event", "grid"}});
        QApplication::processEvents();
        require(!button->isVisible() && !next->isEnabled() && !next->isVisible() &&
                access->isVisible() && access->isEnabled() && !access->geometry().intersects(hint->geometry()) &&
                title->text() == heading && guide.rect().contains(access->geometry()), "guide invited blocked input");
        if (reason == "access" && !prefix.isEmpty())
            require(guide.grab().save(prefix + "-access.png"), "guide access image");
    }
    guide.receive(status);
    require(button->isVisible() && next->isEnabled() && title->text() == "Open the grid", "guide did not recover");
    QTest::keyClick(access, Qt::Key_Space);
    auto dialog = guide.findChild<QDialog *>();
    require(dialog && dialog->isVisible() && dialog->isModal() && !access->isEnabled(), "guide access dialog");
    QTest::keyClick(dialog, Qt::Key_Escape);
    require(QTest::qWaitFor([&] { return access->isEnabled() && !guide.findChild<QDialog *>(); }, 1000) &&
            title->text() == "Open the grid", "guide lost its step on Escape");
    guide.activateWindow();
    QTest::qWait(20);
    const auto centre = button->geometry().center();
    auto mark = QJsonObject{{"event", "marked"}, {"width", guide.width()}, {"height", guide.height()},
                            {"x", centre.x()}, {"y", centre.y()}};
    const QJsonObject hidden{{"event", "hidden"}};
    guide.receive({{"event", "grid"}});
    auto wrong = mark;
    wrong["width"] = guide.width() + 1;
    guide.receive(wrong);
    guide.receive(hidden);
    require(title->text() == "Open the grid", "unproven mark accepted");
    guide.receive(mark);
    require(hint->text().startsWith("On target"), "ignored target");
    auto paused = status;
    paused["availability"] = "paused";
    guide.receive(paused);
    guide.receive(status);
    guide.receive(hidden);
    require(title->text() == "Open the grid", "kept a mark through pause");
    guide.receive(mark);
    guide.resize(guide.width() + 10, guide.height());
    guide.receive(hidden);
    require(title->text() == "Open the grid", "kept aim across a resize");
    guide.resize(guide.width() - 10, guide.height());
    guide.receive(mark);
    save("aim");
    guide.receive(hidden);
    require(title->text() == "Try a real click", "lost aim on Escape");
    save("enable");
    status["actions"] = true;
    guide.receive(status);
    require(title->text() == "Click with the keyboard", "missed opt-in");
    save("click");
    QTest::keyClick(button, Qt::Key_Space);
    auto release = mark;
    release["event"] = "released";
    release["time"] = 1;
    guide.receive(release);
    QTest::mouseClick(button, Qt::LeftButton);
    require(title->text() == "Click with the keyboard", "an ordinary click or a key completed practice");
    timespec now{};
    clock_gettime(CLOCK_MONOTONIC, &now);
    release["time"] = qint64(now.tv_sec) * 1000 + now.tv_nsec / 1000000;
    auto elsewhere = release;
    elsewhere["x"] = 0;
    guide.receive(elsewhere);
    require(title->text() == "Click with the keyboard", "an unrelated release completed practice");
    paused["actions"] = true;
    guide.receive(paused);
    guide.receive(release);
    guide.receive(status);
    guide.receive(release);
    require(title->text() == "Click with the keyboard", "combined a local click and a release across a pause");
    QTest::mouseClick(button, Qt::LeftButton);
    require(title->text() == "You clicked the practice button", "paired click did not finish practice");
    save("done");
    back->click();
    back->click();
    back->click();
    require(title->text() == "Open the grid", "cannot go back with pointer actions on");
    next->click();
    require(title->text() == "Click with the keyboard", "Next missed the live click step");
    next->click();
    QTest::keyClick(next, Qt::Key_Space);
    require(!guide.isVisible(), "guide did not close");
    std::puts("PASS   Getting Started, discovery without a bus, aiming, enabling and verifying a click");
}

int main(int argc, char **argv) {
    if (argc == 3 && !std::strcmp(argv[1], "--check") && !std::strcmp(argv[2], "--json")) {
        auto fixture = qgetenv("ARPINO_FIXTURE_REPORT");
        if (fixture.isEmpty()) return 2;
        std::puts(fixture.constData());
        return qEnvironmentVariableIntValue("ARPINO_FIXTURE_EXIT");
    }
    QApplication::setAttribute(Qt::AA_DontUseNativeDialogs);
    QApplication app(argc, argv);
    try {
        checkMask();
        require(argc == 2 || argc == 3, "need the selftest executable");
        Editor::program = QString::fromLocal8Bit(argv[1]);
        const auto initial = Editor().initial;
        checkFiles(initial);
        checkActionKeys(initial);
        checkLegends(initial);
        const auto light = app.palette();
        QPalette dark(QColor("#292c33"));
        dark.setColor(QPalette::Base, QColor("#202328"));
        for (auto role : {QPalette::ButtonText, QPalette::Text, QPalette::WindowText})
            dark.setColor(role, QColor("#f4f5f7"));
        for (bool isDark : {false, true}) {
            QApplication::setPalette(isDark ? dark : light);
            checkPermissions(argc == 3 ? QString(argv[2]) + (isDark ? "/permissions-dark" : "/permissions-light") : QString());
            checkGuide(argc == 3 ? QString(argv[2]) + (isDark ? "/guide-dark" : "/guide-light") : QString());
            for (const auto &size : {QSize(860, 540), QSize(900, 600), QSize(1200, 800)}) {
                const QString name = (isDark ? "dark-" : "light-") + QString::number(size.width());
                run(initial, size, argc == 3 ? QString(argv[2]) + "/settings-" + name : QString());
                std::printf("PASS   %s   all panes, focus, physical keys, draft and save\n", qPrintable(name));
            }
        }
    } catch (const std::exception &failure) {
        std::fprintf(stderr, "FAIL   %s\n", failure.what());
        return 1;
    }
}
