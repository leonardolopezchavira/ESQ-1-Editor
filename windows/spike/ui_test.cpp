// ESQ-1 Editor for Windows, phase 1 spike: window and drawing test.
//
// Opens a resizable window in the Mac panel's 1160 x 792 design space, drawn with
// DPF's DGL + NanoVG (the same stack the plug-in editors will use). It shows a
// display line, the screen scale factor and the MIDI ports, and a button whose LED
// toggles on click, so mouse input and high-DPI scaling can be checked by eye.

#include "NanoVG.hpp"
#include "Application.hpp"
#include "RtMidi.h"

#include <algorithm>
#include <string>
#include <vector>

START_NAMESPACE_DGL

class TestWindow : public NanoStandaloneWindow
{
public:
    explicit TestWindow(Application& app)
        : NanoStandaloneWindow(app)
    {
        loadSharedResources();

        try {
            RtMidiIn in;
            for (unsigned i = 0; i < in.getPortCount(); ++i) ports.push_back("in  " + in.getPortName(i));
            RtMidiOut out;
            for (unsigned i = 0; i < out.getPortCount(); ++i) ports.push_back("out " + out.getPortName(i));
        } catch (const RtMidiError& e) {
            ports.push_back("MIDI error: " + e.getMessage());
        }
        if (ports.empty()) ports.push_back("no MIDI ports found");
        done();
    }

protected:
    void onNanoDisplay() override
    {
        const float w = getWidth(), h = getHeight();
        const float k = std::min(w / 1160.f, h / 792.f);
        const float ox = (w - 1160.f * k) / 2.f, oy = (h - 792.f * k) / 2.f;
        scale = k; offX = ox; offY = oy;

        // panel face
        beginPath(); rect(0, 0, w, h); fillColor(30, 30, 32); fill();
        save();
        translate(ox, oy);
        NanoVG::scale(k, k);

        beginPath(); roundedRect(12, 12, 1136, 768, 10); fillColor(52, 52, 56); fill();

        // display window
        beginPath(); roundedRect(300, 40, 560, 110, 6); fillColor(8, 12, 10); fill();
        fontFaceId(0);
        fontSize(30);
        fillColor(107, 237, 196);
        textAlign(ALIGN_LEFT | ALIGN_MIDDLE);
        text(324, 78, "ESQ-1 EDITOR READY", nullptr);
        fontSize(18);
        fillColor(107, 237, 196, 150);
        text(324, 118, "WINDOW TEST 0.1", nullptr);

        // button with LED
        beginPath(); roundedRect(btnX, btnY, btnW, btnH, 6); fillColor(150, 150, 156); fill();
        beginPath(); circle(btnX + btnW / 2, btnY - 14, 6);
        fillColor(lit ? Color(255, 60, 40) : Color(80, 30, 26)); fill();
        fontSize(15); fillColor(20, 20, 20); textAlign(ALIGN_CENTER | ALIGN_MIDDLE);
        text(btnX + btnW / 2, btnY + btnH / 2, "CLICK", nullptr);

        // facts to read off the screen
        fontSize(17); fillColor(230, 230, 230); textAlign(ALIGN_LEFT | ALIGN_TOP);
        const std::string info = "Window " + std::to_string(getWidth()) + " x " + std::to_string(getHeight()) +
            " px, scale factor " + std::to_string(getScaleFactor()).substr(0, 4) +
            ", clicks " + std::to_string(clicks);
        text(60, 260, info.c_str(), nullptr);
        float y = 300;
        text(60, y, "MIDI ports:", nullptr);
        for (const auto& p : ports) { y += 26; if (y > 740) break; text(80, y, p.c_str(), nullptr); }

        restore();
    }

    bool onMouse(const MouseEvent& ev) override
    {
        if (!ev.press || ev.button != 1) return false;
        const float x = (ev.pos.getX() - offX) / scale, y = (ev.pos.getY() - offY) / scale;
        if (x >= btnX && x <= btnX + btnW && y >= btnY && y <= btnY + btnH) {
            lit = !lit;
            ++clicks;
            repaint();
            return true;
        }
        return false;
    }

    void onReshape(uint width, uint height) override
    {
        NanoStandaloneWindow::onReshape(width, height);
        repaint();
    }

private:
    std::vector<std::string> ports;
    bool lit = false;
    int clicks = 0;
    float scale = 1, offX = 0, offY = 0;
    static constexpr float btnX = 940, btnY = 70, btnW = 90, btnH = 44;
};

END_NAMESPACE_DGL

int main()
{
    USE_NAMESPACE_DGL;
    Application app;
    TestWindow win(app);
    const double s = win.getScaleFactor();
    win.setGeometryConstraints(static_cast<uint>(940 * s), static_cast<uint>(642 * s), true);  // keep the panel's shape
    win.setResizable(true);
    win.setSize(static_cast<uint>(1160 * s), static_cast<uint>(792 * s));
    win.setTitle("ESQ-1 Editor: window test");
    win.show();
    app.exec();
    return 0;
}
