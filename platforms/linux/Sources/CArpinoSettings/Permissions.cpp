#include "arpino_settings.h"
#include "Permissions.hpp"
#include <QApplication>
#include <QDialogButtonBox>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLabel>
#include <QPushButton>
#include <QScrollArea>
#include <QStyle>
#include <QVBoxLayout>
#include <signal.h>
#include <sys/prctl.h>
#include <unistd.h>

static QLabel *label(const QString &text, bool bold = false) {
    auto result = new QLabel;
    result->setTextFormat(Qt::PlainText);
    result->setWordWrap(true);
    result->setText(text);
    auto font = result->font();
    font.setBold(bold);
    result->setFont(font);
    return result;
}

PermissionsDialog::PermissionsDialog(const QString &program, QWidget *parent) : QDialog(parent) {
    setWindowTitle("Check Permissions");
    resize(606, 590);
    setMinimumSize(430, 370);
    auto root = new QVBoxLayout(this);
    root->setContentsMargins(18, 16, 18, 14);
    root->setSpacing(10);
    heading = label({}, true);
    auto font = heading->font();
    font.setPointSizeF(font.pointSizeF() * 1.4);
    heading->setFont(font);
    root->addWidget(heading);
    root->addWidget(label("This check leaves your permissions and settings unchanged. "
                          "It never takes control of a keyboard or moves the pointer."));
    results = new QScrollArea;
    results->setWidgetResizable(true);
    results->setAccessibleName("Desktop access checks");
    root->addWidget(results, 1);
    nextLaunch = label({});
    root->addWidget(nextLaunch);
    auto buttons = new QDialogButtonBox(QDialogButtonBox::Close);
    refresh = buttons->addButton("Check Again", QDialogButtonBox::ActionRole);
    root->addWidget(buttons);
    connect(refresh, &QPushButton::clicked, this, &PermissionsDialog::start);
    connect(buttons, &QDialogButtonBox::rejected, this, &QDialog::reject);
    buttons->button(QDialogButtonBox::Close)->setFocus();

    check.setProgram(program);
    check.setArguments({"--check", "--json"});
    check.setStandardInputFile(QProcess::nullDevice());
    check.setStandardErrorFile(QProcess::nullDevice());
    const auto owner = getpid();
    check.setChildProcessModifier([owner] {
        if (prctl(PR_SET_PDEATHSIG, SIGTERM, 0, 0, 0) != 0 || getppid() != owner) _exit(1);
    });
    timeout.setSingleShot(true);
    connect(&timeout, &QTimer::timeout, &check, &QProcess::kill);
    connect(&check, &QProcess::readyReadStandardOutput, this, [this] {
        if (check.bytesAvailable() > 16384) check.kill();
    });
    connect(&check, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) finish(false, -1);
    });
    connect(&check, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        finish(status == QProcess::NormalExit && timeout.isActive(), code);
    });
    start();
}

PermissionsDialog::~PermissionsDialog() {
    if (check.state() != QProcess::NotRunning) {
        check.disconnect(this);
        check.kill();
        check.waitForFinished(500);
    }
}

void PermissionsDialog::start() {
    if (check.state() != QProcess::NotRunning) return;
    refresh->setEnabled(false);
    heading->setText("Checking desktop access…");
    nextLaunch->clear();
    delete results->takeWidget();
    timeout.start(8000);
    check.start(QIODevice::ReadOnly);
}

void PermissionsDialog::finish(bool validExit, int code) {
    timeout.stop();
    refresh->setEnabled(true);
    const auto bytes = check.readAllStandardOutput();
    if (validExit && present(bytes, code)) return;
    heading->setText("Could not complete the checks");
    nextLaunch->setText("Try again or run arpino --check in a terminal for details.");
}

bool PermissionsDialog::present(const QByteArray &bytes, int code) {
    if (bytes.size() > 16384) return false;
    const auto report = QJsonDocument::fromJson(bytes).object();
    const auto rows = report["checks"].toArray();
    if (report["format"].toInt() != 1 || !report["savedPointerActions"].isBool() || rows.size() != 7) return false;
    int failed = 0;
    for (const auto &value : rows) {
        const auto row = value.toObject();
        if (row["title"].toString().isEmpty() || row["detail"].toString().isEmpty() || !row["ok"].isBool()) return false;
        if (!row["ok"].toBool()) ++failed;
    }
    if (code != (failed ? 1 : 0)) return false;
    heading->setText(failed == 0 ? "All access checks passed" : failed == 1 ? "One check needs attention"
                                                                          : QString("%1 checks need attention").arg(failed));
    auto page = new QWidget;
    auto list = new QVBoxLayout(page);
    list->setSpacing(12);
    list->setContentsMargins(14, 14, 14, 14);
    for (const auto &value : rows) {
        const auto row = value.toObject();
        const bool ok = row["ok"].toBool();
        auto box = new QHBoxLayout;
        auto icon = new QLabel;
        const auto symbol = ok ? QStyle::SP_DialogApplyButton : QStyle::SP_MessageBoxWarning;
        icon->setPixmap(style()->standardIcon(symbol).pixmap(20, 20));
        icon->setAccessibleName(ok ? "Passed" : "Needs attention");
        box->addWidget(icon, 0, Qt::AlignTop);
        box->setSpacing(10);
        auto text = new QVBoxLayout;
        text->setSpacing(2);
        text->addWidget(label(row["title"].toString(), true));
        text->addWidget(label(row["detail"].toString()));
        box->addLayout(text, 1);
        list->addLayout(box);
    }
    const auto discovery = report["desktopAccessibility"];
    list->addWidget(label("Control discovery (optional)", true));
    list->addWidget(label(!discovery.isBool()
        ? "Desktop accessibility is unavailable. Check that AT-SPI is running."
        : discovery.toBool() ? "Desktop accessibility is on. Apps choose which controls to expose."
                             : "Desktop accessibility is off. For Firefox, enable it in Getting Started or Settings → General."));
    list->addStretch();
    results->setWidget(page);
    nextLaunch->setText(report["savedPointerActions"].toBool()
                        ? "Pointer Actions are saved on. A new launch can move and click when ready."
                        : "Pointer Actions are saved off. A new launch starts in preview.");
    return true;
}

extern "C" int arpino_permissions_run(int argc, char **argv) {
    QApplication app(argc, argv);
    QApplication::setApplicationName("Arpino");
    QApplication::setDesktopFileName("works.merisi.arpino");
    PermissionsDialog window(QApplication::applicationDirPath() + "/arpino");
    window.show();
    return app.exec();
}
