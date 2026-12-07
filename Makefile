AS ?= as
LD ?= ld
OBJCOPY ?= objcopy
PYTHON ?= python3
QEMU ?= qemu-system-i386
BUILD := build

.PHONY: all run clean

all: $(BUILD)/myscreen.img

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/boot.o: boot/boot.S | $(BUILD)
	$(AS) --32 -o $@ $<

$(BUILD)/boot.elf: $(BUILD)/boot.o boot/boot.ld
	$(LD) -m elf_i386 -T boot/boot.ld -o $@ $(BUILD)/boot.o

$(BUILD)/boot.bin: $(BUILD)/boot.elf
	$(OBJCOPY) -O binary $< $@

$(BUILD)/kernel.o: kernel/kernel.S kernel/fs.inc kernel/version.inc | $(BUILD)
	$(AS) --32 -o $@ $<

$(BUILD)/kernel.elf: $(BUILD)/kernel.o kernel/kernel.ld
	$(LD) -m elf_i386 -T kernel/kernel.ld -o $@ $(BUILD)/kernel.o

$(BUILD)/kernel.bin: $(BUILD)/kernel.elf
	$(OBJCOPY) -O binary $< $@

$(BUILD)/myscreen.img: $(BUILD)/boot.bin $(BUILD)/kernel.bin tools/mkimage.py
	$(PYTHON) tools/mkimage.py $(BUILD)/boot.bin $(BUILD)/kernel.bin $@

run: all
	$(QEMU) -m 16M -drive file=$(BUILD)/myscreen.img,format=raw,if=floppy -boot order=a

clean:
	rm -rf $(BUILD)
