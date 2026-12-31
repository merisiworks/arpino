#include "Guide.hpp"
#include "DesktopAccessibility.hpp"
#include "Permissions.hpp"
#include "arpino_settings.h"
#include <QApplication>
#include <QFrame>
#include <QHBoxLayout>
#include <QJsonDocument>
#include <QLabel>
#include <QMouseEvent>
#include <QPainter>
#include <QProgressBar>
#include <QPushButton>
#include <QSocketNotifier>
#include <QVBoxLayout>
#include <QWindow>
#include <cerrno>
#include <cmath>
#include <ctime>
#include <functional>
#include <sys/socket.h>
#include <unistd.h>

static qint64 milliseconds() {
    timespec time{};
    clock_gettime(CLOCK_MONOTONIC, &time);
    return qint64(time.tv_sec) * 1000 + time.tv_nsec / 1000000;
}

// A real, accessible button. Only its own left-button release can finish
// practice, and only paired with the listener's report of a posted release.
class PracticeTarget final : public QPushButton {
public:
    PracticeTarget() : QPushButton("Practice button") {
        setObjectName("practice");
        setAutoDefault(false);
        setMinimumSize(260, 94);
        setCursor(Qt::PointingHandCursor);
        auto face = font();
        face.setWeight(QFont::DemiBold);
        face.setPointSizeF(face.pointSizeF() * 1.18);
        setFont(face);
    }

    std::function<void()> releasedInside;
    bool aimed = false;

protected:
    void mouseReleaseEvent(QMouseEvent *event) override {
        const bool hit = isDown() && event->button() == Qt::LeftButton && hitButton(event->pos());
        QPushButton::mouseReleaseEvent(event);
        if (hit && releasedInside) releasedInside();
    }

    void paintEvent(QPaintEvent *) override {
        QPainter p(this);
        p.setRenderHint(QPainter::Antialiasing);
        auto color = palette().color(QPalette::Highlight);
        const auto box = QRectF(rect()).adjusted(5, 5, -5, -5);
        if (isDown() || aimed) color = color.darker(120);
        else if (underMouse()) color = color.lighter(108);
        if (hasFocus() || aimed) {
            p.setPen(QPen(palette().color(QPalette::Text), 2, hasFocus() ? Qt::DashLine : Qt::SolidLine));
            p.drawRoundedRect(box.adjusted(-4, -4, 4, 4), 15, 15);
        }
        p.setPen(Qt::NoPen);
        p.setBrush(color);
        p.drawRoundedRect(box, 11, 11);
        const auto ink = palette().color(QPalette::HighlightedText);
        p.setPen(QPen(ink, 2));
        const auto center = box.center();
        const auto width = fontMetrics().horizontalAdvance(text());
        const QPointF icon(center.x() - width / 2 - 11, center.y());
        p.setBrush(Qt::NoBrush);
        p.drawEllipse(icon, 10, 10);
        p.setBrush(ink);
        p.drawEllipse(icon, 3, 3);
        p.drawText(box.translated(16, 0), Qt::AlignCenter, text());
    }
};

GettingStarted::GettingStarted(const QString &checkProgram) {
    setWindowTitle("Getting Started with Arpino");
    resize(620, 490);
    setMinimumSize(550, 470);
    root = new QVBoxLayout(this);
    root->setContentsMargins(28, 24, 28, 20);
    root->setSpacing(13);
    auto header = new QHBoxLayout;
    root->addLayout(header);
    auto label = [](const char *name, double scale, QFont::Weight weight) {
        auto l = new QLabel;
        l->setObjectName(name);
        l->setTextFormat(Qt::PlainText);
        auto face = l->font();
        face.setPointSizeF(face.pointSizeF() * scale);
        face.setWeight(weight);
        l->setFont(face);
        return l;
    };
    counter = label("step", 1, QFont::DemiBold);
    header->addWidget(counter);
    header->addStretch();
    mode = label("mode", 1, QFont::DemiBold);
    header->addWidget(mode);
    progress = new QProgressBar;
    progress->setAccessibleName("Guide progress");
    progress->setRange(0, int(Step::Done) + 1);
    progress->setTextVisible(false);
    progress->setFixedHeight(6);
    root->addWidget(progress);
    title = label("guideTitle", 1.65, QFont::DemiBold);
    root->addWidget(title);
    body = label("instructions", 1.07, QFont::Normal);
    body->setWordWrap(true);
    body->setAlignment(Qt::AlignLeft | Qt::AlignTop);
    body->setMinimumHeight(3 * body->fontMetrics().lineSpacing() + 2);
    root->addWidget(body);
    root->addStretch();
    discovery = new DesktopAccessibility(DesktopAccessibility::Mode::Guide);
    discovery->stateChanged = [this] {
        if (!discovery->isVisible()) return;
        refreshDiscovery();
        if (discovery->state() == DesktopAccessibility::State::Enabling) next->setFocus();
    };
    root->addWidget(discovery);
    target = new PracticeTarget;
    root->addWidget(target, 0, Qt::AlignCenter);
    hint = label("practiceHint", 1, QFont::Medium);
    hint->setAlignment(Qt::AlignCenter);
    hint->setWordWrap(true);
    hint->setMinimumHeight(2 * hint->fontMetrics().lineSpacing() + 2);
    root->addWidget(hint);
    root->addStretch();
    auto line = new QFrame;
    line->setFrameShape(QFrame::HLine);
    root->addWidget(line);
    status = label("listenerStatus", 1, QFont::Normal);
    status->setWordWrap(true);
    status->setMinimumHeight(2 * status->fontMetrics().lineSpacing() + 2);
    status->setText("Waiting for the Arpino tray app…");
    root->addWidget(status);
    footer = new QHBoxLayout;
    root->addLayout(footer);
    back = new QPushButton("Back");
    permissions = new QPushButton("Check Permissions…");
    permissions->setObjectName("guidePermissions");
    auto skip = new QPushButton("Skip guide");
    skip->setObjectName("guideSkip");
    next = new QPushButton("Next");
    next->setObjectName("guideNext");
    back->setObjectName("guideBack");
    for (auto button : {back, permissions, skip, next}) button->setAutoDefault(false);
    footer->addWidget(back);
    footer->addWidget(permissions);
    footer->addStretch();
    footer->addWidget(skip);
    footer->addWidget(next);
    connect(permissions, &QPushButton::clicked, this, [this, checkProgram] {
        // Keep the guide on its current step. The same passive check as the
        // tray runs locally without a command channel back to the listener.
        auto dialog = new PermissionsDialog(checkProgram, this);
        dialog->setAttribute(Qt::WA_DeleteOnClose);
        permissions->setEnabled(false);
        connect(dialog, &QDialog::finished, this, [this] {
            permissions->setEnabled(true);
            permissions->setFocus();
        });
        dialog->open();
    });
    connect(skip, &QPushButton::clicked, this, [this] {
        if (step != Step::Done) { previous = step; go(Step::Done); }
        else go(Step::Discovery);
    });
    connect(next, &QPushButton::clicked, this, [this] {
        switch (step) {
        case Step::Discovery: go(Step::Open); break;
        case Step::Open: go(actions ? Step::Click : Step::Aim); break;
        case Step::Aim: go(actions ? Step::Click : Step::Enable); break;
        case Step::Enable: case Step::Click: previous = step; go(Step::Done); break;
        case Step::Done: accept(); break;
        }
    });
    connect(back, &QPushButton::clicked, this, [this] {
        if (step == Step::Done) go(previous == Step::Click && !actions ? Step::Enable : previous);
        else if (step == Step::Open || availability == "access") go(Step::Discovery);
        else if (step == Step::Click && !actions) go(Step::Enable);
        else if (step == Step::Click || step == Step::Enable) go(Step::Aim);
        else go(Step::Open);
    });
    connect(target, &QPushButton::clicked, this, [this] {
        if (step != Step::Done) hint->setText("Try the grid with your keyboard to complete this step.");
    });
    target->releasedInside = [this] {
        if (step == Step::Click && actions && isActiveWindow()) { localRelease = milliseconds(); checkClick(); }
    };
    connect(progress, &QProgressBar::valueChanged, this, [skip, this](int value) {
        skip->setText(value == progress->maximum() ? "Start again" : "Skip guide");
    });
    refresh();
    (next->isEnabled() ? next : permissions)->setFocus();
}

void GettingStarted::go(Step destination) {
    step = destination;
    aimed = false;
    localRelease = postedRelease = 0;
    if (step != Step::Done) finished = false;
    refresh();
    if (step == Step::Discovery && next->isEnabled()) next->setFocus();
}

bool GettingStarted::event(QEvent *event) {
    if (event->type() == QEvent::WindowDeactivate || event->type() == QEvent::Resize ||
        event->type() == QEvent::Move || event->type() == QEvent::Hide) {
        localRelease = postedRelease = 0;
        if (aimed) { aimed = false; refresh(); }
    }
    return QDialog::event(event);
}

void GettingStarted::refresh() {
    // Control discovery uses the session bus, even before input devices are available.
    const bool offer = step == Step::Discovery && (availability == "ready" || availability == "access");
    const bool blocked = !offer && availability != "ready" && step != Step::Done;
    const bool checkAccess = blocked && availability == "access";
    // Move the same button into the practice area so keyboard and screen
    // reader users have just one Check Permissions action on either page.
    if (checkAccess && footer->indexOf(permissions) >= 0) {
        footer->removeWidget(permissions);
        root->insertWidget(root->indexOf(target), permissions, 0, Qt::AlignCenter);
        permissions->setMinimumSize(232, 52);
    } else if (!checkAccess && root->indexOf(permissions) >= 0) {
        root->removeWidget(permissions);
        permissions->setMinimumSize(0, 0);
        footer->insertWidget(1, permissions);
    }
    if (blocked && (next->hasFocus() || target->hasFocus() || (back->hasFocus() && !checkAccess)))
        permissions->setFocus();
    progress->setVisible(!blocked);
    back->setVisible(!blocked || checkAccess);
    next->setVisible(!blocked);
    next->setEnabled(!blocked);
    target->setVisible(!offer && availability == "ready");
    discovery->setVisible(offer);
    mode->setText(actions ? "Pointer Actions on" : "Preview only");
    if (blocked) {
        counter->setText("Getting Started");
        progress->setValue(0);
        back->setEnabled(checkAccess);
        next->setText("Next");
        if (checkAccess) {
            title->setText("Check desktop access");
            body->setText("Before you try the grid, check which devices and desktop services Arpino can use. "
                          "This check leaves your settings alone.");
            hint->setText("After fixing access, choose Resume Arpino in the tray if needed.");
        } else if (availability == "paused") {
            title->setText("Arpino is paused");
            body->setText("Choose Resume Arpino from the tray when you’re ready to try the grid.");
            hint->setText("Opening this guide leaves Arpino paused.");
        } else if (availability == "editing") {
            title->setText("Finish in Settings");
            body->setText("Finish any edits and close Settings before trying the grid.");
            hint->setText("Your practice will continue here.");
        } else {
            title->setText("Waiting for the grid");
            body->setText("Arpino can’t open the grid right now. Check the status below or use Check Permissions.");
            hint->setText("Practice will be available here when Arpino is ready.");
        }
        return;
    }
    int number = int(step) + 1;
    counter->setText(QString("Getting Started    %1 of %2").arg(number).arg(progress->maximum()));
    progress->setValue(number);
    target->aimed = aimed;
    target->update();
    back->setEnabled(step != Step::Discovery);
    if (!offer) next->setText(step == Step::Done ? "Close" : "Next");
    const auto opening = display.isEmpty() ? QString("Check the tray for setup instructions") : display;
    const auto key = confirm.isEmpty() ? QString("the click key") : confirm;
    switch (step) {
    case Step::Discovery:
        title->setText("Find buttons and links");
        body->setText("Arpino can show keyboard labels on controls in Firefox and other supported apps. "
                      "The grid works even when control discovery is off.");
        refreshDiscovery();
        break;
    case Step::Open:
        title->setText("Open the grid");
        body->setText(QString("%1 to open the grid. Release the shortcut before typing the first letter. "
                              "Keep this window in front. Escape closes the grid.").arg(opening));
        hint->setText(actions ? "Clicks are live. To practise without moving the pointer, turn off Pointer Actions in the tray."
                              : "You can aim here without moving the pointer or clicking.");
        break;
    case Step::Aim:
        title->setText("Aim at the practice button");
        body->setText(actions
            ? "Type the two letters over the button in order. With guidance off, releasing the third key "
              "can click immediately."
            : "Type the two letters over the button in order, first the row, then the column. "
              "For a closer aim, type the small letter nearest the centre. Backspace goes back one step.");
        hint->setText(aimed ? "On target. Press Escape to close the grid." : "Watch the mark as the grid narrows.");
        break;
    case Step::Enable:
        title->setText("Try a real click");
        body->setText("Choose Turn On Pointer Actions from Arpino’s tray menu when you’re ready. "
                      "This allows movement and clicks in other apps too. Arpino remembers the choice.");
        hint->setText("You can stay in preview and skip this step.");
        break;
    case Step::Click:
        title->setText("Click with the keyboard");
        body->setText(QString("%1 and type the two letters over the button. When the mark is on it, "
                              "press %2 to click. With guidance off, releasing the third key can click too.").arg(opening, key));
        hint->setText(aimed ? QString("On target. Press %1 to confirm.").arg(key)
                            : "A click from Arpino completes this step.");
        break;
    case Step::Done:
        title->setText(finished ? "You clicked the practice button" : "Keep the shortcuts handy");
        body->setText(QString("%1 for the grid. %2 Press %3 inside the grid for Free Mode.")
                      .arg(opening, quick.isEmpty() || quick == "No shortcut"
                          ? QString("Choose a Quick Mode shortcut in Settings.")
                          : quick + " for Quick Mode.", freeKey));
        hint->setText("For an emergency release and pause, press Left Ctrl + Right Ctrl + Escape.");
        break;
    }
}

void GettingStarted::refreshDiscovery() {
    const auto state = discovery->state();
    next->setText(state == DesktopAccessibility::State::Off ? "Not now" : "Next");
    if (state == DesktopAccessibility::State::On && availability == "access")
        hint->setText("Choose Next to check device access before trying the grid or Quick Mode.");
    else if (state == DesktopAccessibility::State::On && !quick.isEmpty() && quick != "No shortcut")
        hint->setText(QString("Switch to Firefox or another supported app. %1 to see Quick Mode labels.").arg(quick));
    else
        hint->setText("You can change this later in Settings → General → Control discovery.");
}

void GettingStarted::checkClick() {
    const auto now = milliseconds();
    if (step != Step::Click || !actions || !isActiveWindow() || !localRelease || !postedRelease ||
        postedRelease > now || now - localRelease > 450 || now - postedRelease > 450) return;
    previous = Step::Click;
    finished = true;
    go(Step::Done);
}

bool GettingStarted::onTarget(const QJsonObject &message) const {
    const auto point = QPointF(message.value("x").toDouble(-1), message.value("y").toDouble(-1));
    return std::abs(message.value("width").toDouble() - width()) < 1 &&
           std::abs(message.value("height").toDouble() - height()) < 1 &&
           QRectF(target->geometry()).contains(point);
}

void GettingStarted::receive(const QJsonObject &message) {
    const auto event = message.value("event").toString();
    if (event == "reopen") {
        if (isMinimized()) showNormal();
        auto window = QApplication::activeModalWidget();
        if (!window) window = this;
        if (auto handle = window->windowHandle()) handle->requestActivate();
        QApplication::alert(window);
    } else if (event == "status") {
        status->setText(message.value("status").toString());
        const bool initial = availability.isEmpty();
        availability = message.value("availability").toString("waiting");
        if (availability != "ready") {
            aimed = false;
            localRelease = postedRelease = 0;
            if (step == Step::Aim) step = Step::Open;
        }
        display = message.value("display").toString();
        quick = message.value("quick").toString();
        confirm = message.value("confirm").toString();
        freeKey = message.value("freeKey").toString("M");
        bool enabled = message.value("actions").toBool();
        const bool changed = enabled != actions;
        actions = enabled;
        if (changed && actions && step == Step::Enable) go(Step::Click);
        else if (changed && !actions && step == Step::Click) go(Step::Enable);
        else refresh();
        if (initial && next->isEnabled()) next->setFocus();
    } else if (availability != "ready") {
        return;
    } else if (event == "released") {
        if (step == Step::Click && actions && isActiveWindow() && onTarget(message)) {
            postedRelease = message.value("time").toInteger();
            checkClick();
        }
    } else if (event == "grid" || event == "marked") {
        if (!isActiveWindow()) { aimed = false; return; }
        if (step == Step::Open) go(actions ? Step::Click : Step::Aim);
        if (step != Step::Aim && step != Step::Click) return;
        aimed = event == "marked" && onTarget(message);
        refresh();
        if (event == "marked" && !aimed) hint->setText("Try a spot closer to the middle of the button.");
    } else if (event == "hidden") {
        if (step == Step::Aim) go(aimed && isActiveWindow() ? (actions ? Step::Click : Step::Enable) : Step::Open);
        else if (aimed) { aimed = false; refresh(); }
    } else if (event == "other" && aimed) {
        aimed = false;
        refresh();
    }
}

int arpino_guide_run(int argc, char **argv) {
    QApplication app(argc, argv);
    QApplication::setApplicationName("Arpino");
    QApplication::setDesktopFileName("works.merisi.arpino");
    GettingStarted guide(QApplication::applicationDirPath() + "/arpino");
    QSocketNotifier updates(STDIN_FILENO, QSocketNotifier::Read);
    QObject::connect(&updates, &QSocketNotifier::activated, &guide, [&] {
        char data[8192];
        const auto count = recv(STDIN_FILENO, data, sizeof data, MSG_DONTWAIT | MSG_TRUNC);
        if (count < 0 && (errno == EINTR || errno == EAGAIN)) return;
        if (count <= 0 || count > ssize_t(sizeof data)) { app.quit(); return; }
        guide.receive(QJsonDocument::fromJson(QByteArray::fromRawData(data, count)).object());
    });
    guide.show();
    return app.exec();
}
