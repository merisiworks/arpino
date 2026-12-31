#pragma once
#include <QGroupBox>
#include <functional>
#include <optional>

class QAbstractButton;
class QLabel;

// This is a desktop preference, independent of the layout and Pointer Actions.
class DesktopAccessibility final : public QGroupBox {
public:
    enum class Mode { Settings, Guide };
    enum class State { Checking, Unavailable, Off, Enabling, On };

    explicit DesktopAccessibility(Mode mode = Mode::Settings);
    State state() const { return current; }
    std::function<void()> stateChanged;

private:
    const Mode mode;
    State current = State::Checking;
    QAbstractButton *control;
    QLabel *detail;
    bool busy = false;
    void refresh(std::optional<bool> requested = {});
    void display(State state, std::optional<bool> requested = {});
    void confirm(bool value);
    void setEnabledOnDesktop(bool value);
    void showEvent(QShowEvent *event) override;
};
