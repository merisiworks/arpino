#include "DesktopAccessibility.hpp"
#include <QApplication>
#include <QCheckBox>
#include <QLabel>
#include <QMessageBox>
#include <QPushButton>
#include <QSignalBlocker>
#include <QVBoxLayout>
#include <QtDBus/QDBusConnection>
#include <QtDBus/QDBusMessage>
#include <QtDBus/QDBusPendingCallWatcher>
#include <QtDBus/QDBusPendingReply>
#include <QtDBus/QDBusVariant>

namespace {
QDBusMessage propertyRequest(const QString &method) {
    auto request = QDBusMessage::createMethodCall("org.a11y.Bus", "/org/a11y/bus",
                                                   "org.freedesktop.DBus.Properties", method);
    request << QString("org.a11y.Status") << QString("IsEnabled");
    return request;
}

const auto explanation = "Find buttons and links in Firefox and other supported apps. "
                         "Other accessibility tools can also inspect controls across your account.";
const auto unavailable = "Desktop accessibility is unavailable. Check that AT-SPI is installed and running.";
}

DesktopAccessibility::DesktopAccessibility() : QGroupBox("Control discovery") {
    auto layout = new QVBoxLayout(this);
    enabled = new QCheckBox("Enable desktop accessibility");
    enabled->setObjectName("desktopAccessibility");
    enabled->setEnabled(false);
    detail = new QLabel("Checking desktop accessibility…");
    detail->setWordWrap(true);
    detail->setContentsMargins(24, 0, 8, 0);
    detail->setTextFormat(Qt::PlainText);
    layout->addWidget(enabled);
    layout->addWidget(detail);
    layout->addStretch();
    connect(enabled, &QCheckBox::toggled, this, &DesktopAccessibility::confirm);
    connect(qApp, &QGuiApplication::applicationStateChanged, this, [this](Qt::ApplicationState state) {
        if (state == Qt::ApplicationActive && isVisible()) refresh();
    });
}

void DesktopAccessibility::showEvent(QShowEvent *event) {
    QGroupBox::showEvent(event);
    refresh();
}

void DesktopAccessibility::refresh(int requested) {
    if (busy) return;
    const auto bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        enabled->setEnabled(false);
        enabled->setAccessibleDescription(unavailable);
        detail->setText(unavailable);
        return;
    }
    busy = true;
    auto pending = bus.asyncCall(propertyRequest("Get"), 1500);
    auto watcher = new QDBusPendingCallWatcher(pending, this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, requested](auto *call) {
        QDBusPendingReply<QDBusVariant> reply = *call;
        call->deleteLater();
        const auto value = reply.isValid() ? reply.value().variant() : QVariant();
        const bool known = value.typeId() == QMetaType::Bool;
        const QSignalBlocker block(enabled);
        enabled->setChecked(known && value.toBool());
        enabled->setEnabled(known);
        if (!known)
            detail->setText(unavailable);
        else if (requested >= 0 && value.toBool() != bool(requested))
            detail->setText("The desktop did not apply the change. Check your account’s accessibility settings.");
        else
            detail->setText(explanation);
        enabled->setAccessibleDescription(detail->text());
        busy = false;
    });
}

void DesktopAccessibility::confirm(bool value) {
    // Show the actual state until the user confirms and the service reports the change.
    const QSignalBlocker block(enabled);
    enabled->setChecked(!value);
    if (busy) return;
    busy = true;
    auto question = new QMessageBox(QMessageBox::Question, "Desktop Accessibility",
        value ? "Enable desktop accessibility for your account?" : "Turn off desktop accessibility for your account?",
        QMessageBox::Cancel, this);
    question->setAttribute(Qt::WA_DeleteOnClose);
    question->setInformativeText(value
        ? "Other accessibility tools in this session can also inspect controls in your apps. "
          "The setting stays on when you quit Arpino."
        : "Screen readers and other accessibility tools may lose access to controls. "
          "Arpino’s grid will still work.");
    auto apply = question->addButton(value ? "Enable Accessibility" : "Turn Off Accessibility", QMessageBox::AcceptRole);
    question->setDefaultButton(QMessageBox::Cancel);
    connect(question, &QDialog::finished, this, [this, question, apply, value] {
        busy = false;
        if (question->clickedButton() == apply) setEnabledOnDesktop(value);
        else refresh();
    });
    question->open();
}

void DesktopAccessibility::setEnabledOnDesktop(bool value) {
    busy = true;
    enabled->setEnabled(false);
    auto request = propertyRequest("Set");
    request << QVariant::fromValue(QDBusVariant(value));
    auto watcher = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(request, 1500), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, value](auto *call) {
        call->deleteLater();
        busy = false;
        // A timeout can mean that the change succeeded but its reply was lost.
        refresh(value ? 1 : 0);
    });
}
