.SILENT:

# Commands of dump.sh: make update | status | help | <setup> (usb = keys, boot / plymouth = grub)
COMMANDS := update status help keys usb pam lock intruder dotfile package custom ai n8n git grub boot plymouth wayland

all: launch

launch:
	bash dump.sh

$(COMMANDS):
	bash dump.sh $@

.PHONY: all launch $(COMMANDS)
