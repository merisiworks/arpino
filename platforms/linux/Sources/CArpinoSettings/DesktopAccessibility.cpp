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

DesktopAccessibility::DesktopAccessibility(Mode mode) : mode(mode) {
    auto layout = new QVBoxLayout(this);
    detail = new QLabel("Checking desktop accessibility…");
    detail->setWordWrap(true);
    detail->setTextFormat(Qt::PlainText);
    if (mode == Mode::Guide) {
        // The guide can offer access, but must never turn it off for an
        // account that already relies on it, for example for a screen reader.
        setTitle("Control discovery (optional)");
        auto button = new QPushButton("Enable Desktop Accessibility…");
        button->setAutoDefault(false);
        button->hide();
        button->setMinimumHeight(40);
        control = button;
        layout->setSpacing(10);
        layout->addWidget(detail);
        layout->addWidget(button, 0, Qt::AlignLeft);
        connect(button, &QPushButton::clicked, this, [this] {
            if (current == State::Off) confirm(true);
        });
    } else {
        setTitle("Control discovery");
        control = new QCheckBox("Enable desktop accessibility");
        detail->setContentsMargins(24, 0, 8, 0);
        layout->addWidget(control);
        layout->addWidget(detail);
        layout->addStretch();
        connect(control, &QAbstractButton::toggled, this, &DesktopAccessibility::confirm);
    }
    control->setObjectName("desktopAccessibility");
    control->setEnabled(false);
    connect(qApp, &QGuiApplication::applicationStateChanged, this, [this](Qt::ApplicationState state) {
        if (state == Qt::ApplicationActive && isVisible()) refresh();
    });
}

void DesktopAccessibility::showEvent(QShowEvent *event) {
    QGroupBox::showEvent(event);
    refresh();
}

void DesktopAccessibility::refresh(std::optional<bool> requested) {
    if (busy) return;
    const auto bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        display(State::Unavailable);
        return;
    }
    busy = true;
    auto pending = bus.asyncCall(propertyRequest("Get"), 1500);
    auto watcher = new QDBusPendingCallWatcher(pending, this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, requested](auto *call) {
        QDBusPendingReply<QDBusVariant> reply = *call;
        call->deleteLater();
        const auto value = reply.isValid() ? reply.value().variant() : QVariant();
        busy = false;
        display(value.typeId() != QMetaType::Bool ? State::Unavailable :
                value.toBool() ? State::On : State::Off, requested);
    });
}

void DesktopAccessibility::display(State state, std::optional<bool> requested) {
    const bool on = state == State::On;
    const bool known = on || state == State::Off;
    current = state;
    if (mode == Mode::Guide) {
        control->setVisible(state == State::Off);
        control->setEnabled(state == State::Off);
    } else {
        const QSignalBlocker block(control);
        control->setChecked(on);
        control->setEnabled(known);
    }
    if (state == State::Enabling)
        detail->setText("Enabling desktop accessibility…");
    else if (!known)
        detail->setText(unavailable);
    else if (requested && on != *requested)
        detail->setText("The desktop did not apply the change. Check your account’s accessibility settings.");
    else if (mode == Mode::Settings)
        detail->setText(explanation);
    else if (on)
        detail->setText("Desktop accessibility is on for your account.");
    else
        detail->setText("Desktop accessibility lets Arpino and other accessibility tools inspect controls "
                        "across your account. It stays on after you quit Arpino.");
    control->setAccessibleDescription(detail->text());
    if (stateChanged) stateChanged();
}

void DesktopAccessibility::confirm(bool value) {
    // Show the actual state until the user confirms and the service reports the change.
    if (control->isCheckable()) {
        const QSignalBlocker block(control);
        control->setChecked(!value);
    }
    if (busy) return;
    busy = true;
    auto question = new QMessageBox(QMessageBox::Question, "Desktop Accessibility",
        value ? "Enable desktop accessibility for your account?" : "Turn off desktop accessibility for your account?",
        QMessageBox::Cancel, this);
    // Plasma's native message box can select the first accept button even
    // with Cancel set as the default. Keep keyboard focus under Qt's control.
    question->setOption(QMessageBox::Option::DontUseNativeDialog);
    question->setAttribute(Qt::WA_DeleteOnClose);
    question->setInformativeText(value
        ? "Other accessibility tools in this session can also inspect controls in your apps. "
          "The setting stays on when you quit Arpino."
        : "Screen readers and other accessibility tools may lose access to controls. "
          "Arpino’s grid will still work.");
    auto apply = question->addButton(value ? "Enable Accessibility" : "Turn Off Accessibility", QMessageBox::AcceptRole);
    question->setDefaultButton(QMessageBox::Cancel);
    question->setEscapeButton(QMessageBox::Cancel);
    connect(question, &QDialog::finished, this, [this, question, apply, value] {
        busy = false;
        if (question->clickedButton() == apply) setEnabledOnDesktop(value);
        else refresh();
    });
    question->open();
    question->button(QMessageBox::Cancel)->setFocus();
}

void DesktopAccessibility::setEnabledOnDesktop(bool value) {
    busy = true;
    if (mode == Mode::Guide) display(State::Enabling);
    else control->setEnabled(false);
    auto request = propertyRequest("Set");
    request << QVariant::fromValue(QDBusVariant(value));
    auto watcher = new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(request, 1500), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, value](auto *call) {
        call->deleteLater();
        busy = false;
        // A timeout can mean that the change succeeded but its reply was lost.
        refresh(value);
    });
}
