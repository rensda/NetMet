#ifndef CHIDSENSORS_H
#define CHIDSENSORS_H

/// Calls `handler` with the name and the value in °C of every temperature sensor that
/// macOS lists as an input device. Macs without usable SMC keys have them only here.
void netmet_hid_read_temperatures(void (^handler)(const char *name, double celsius));

#endif
