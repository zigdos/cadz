#include <OSD.hxx>
#include <Standard.hxx>

// A page has no signals: a wrong memory access ends the program
OSD_SignalMode OSD::SignalMode() { return OSD_SignalMode_AsIs; }
void OSD::SetSignal(OSD_SignalMode, bool) {}
void OSD::SetThreadLocalSignal(OSD_SignalMode, bool) {}
void OSD::SetFloatingSignal(bool) {}
bool OSD::ToCatchFloatingSignals() { return false; }
int OSD::SignalStackTraceLength() { return 0; }
void OSD::SetSignalStackTraceLength(int) {}
void OSD::ControlBreak() {}
bool Standard::StackTrace(char *, int, int, void *, int) { return false; }
