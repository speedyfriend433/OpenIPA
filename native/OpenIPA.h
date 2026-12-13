#include <stdint.h>

char * _Nonnull oi_request(const char * _Nonnull action, const char * _Nonnull arg, const char * _Nonnull root);
uint32_t oi_layout_version(void);
void oi_free(char * _Nonnull ptr);

typedef struct { double x, y; } OIPoint;
typedef struct { OIPoint at; uint32_t owner, event; } OIPointer;
// Six button locations in mask order, followed by the stick center.
OIPointer oi_step(OIPointer previous, uint32_t buttons, OIPoint axis,
                  const OIPoint * _Nonnull targets, OIPoint radius);
