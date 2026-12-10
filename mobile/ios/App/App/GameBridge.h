#ifndef Kamisado_GameBridge_h
#define Kamisado_GameBridge_h
int GameOpen(const char *assets, const char *state);
char *GameNext(int handle);
void GameFree(char *event);
void GameHost(int handle, const char *provider);
void GameFrame(int handle, const char *session, const char *frame);
void GameClose(int handle);
#endif
