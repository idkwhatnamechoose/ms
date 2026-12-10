AS ?= as
LD ?= ld
OBJCOPY ?= objcopy
PYTHON ?= python3
QEMU ?= qemu-system-i386
BUILD := build
PROGRAMS ?= $(BUILD)/HELLO.COM $(BUILD)/VC.COM $(BUILD)/DESKTOP.COM
PROGRAM_FLAGS = $(foreach program,$(PROGRAMS),--program $(program))

.PHONY: all installer vc-floppy run run-c run-installer clean

all: $(BUILD)/myscreen.img $(BUILD)/myscreen-c.img installer

vc-floppy: $(BUILD)/vc-only.img

installer: $(BUILD)/boot.bin $(BUILD)/kernel.bin $(BUILD)/myscreen-c.img $(BUILD)/SETUP.COM $(BUILD)/DESKTOP.COM tools/make_install_set.py tools/mkimage.py
	$(PYTHON) tools/make_install_set.py $(BUILD)/boot.bin $(BUILD)/kernel.bin $(BUILD)/myscreen-c.img $(BUILD)/SETUP.COM $(BUILD)/DESKTOP.COM $(BUILD)/myscreen-install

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

$(BUILD)/hello.o: programs/hello.S | $(BUILD)
	$(AS) --32 -o $@ $<

$(BUILD)/HELLO.COM: $(BUILD)/hello.o programs/com.ld
	$(LD) -m elf_i386 -T programs/com.ld -o $@ $(BUILD)/hello.o

$(BUILD)/vc.o: programs/vc.S | $(BUILD)
	$(AS) --32 -o $@ $<

$(BUILD)/VC.COM: $(BUILD)/vc.o programs/com.ld
	$(LD) -m elf_i386 -T programs/com.ld -o $@ $(BUILD)/vc.o

$(BUILD)/desktop.o: programs/desktop.S | $(BUILD)
	$(AS) --32 -o $@ $<

$(BUILD)/DESKTOP.COM: $(BUILD)/desktop.o programs/com.ld
	$(LD) -m elf_i386 -T programs/com.ld -o $@ $(BUILD)/desktop.o

$(BUILD)/setup.o: programs/setup.S | $(BUILD)
	$(AS) --32 -o $@ $<

$(BUILD)/SETUP.COM: $(BUILD)/setup.o programs/com.ld
	$(LD) -m elf_i386 -T programs/com.ld -o $@ $(BUILD)/setup.o

$(BUILD)/vc-only.img: $(BUILD)/boot.bin $(BUILD)/kernel.bin $(BUILD)/VC.COM tools/mkimage.py
	$(PYTHON) tools/mkimage.py $(BUILD)/boot.bin $(BUILD)/kernel.bin $@ --volume A --program $(BUILD)/VC.COM

$(BUILD)/myscreen.img: $(BUILD)/boot.bin $(BUILD)/kernel.bin $(PROGRAMS) tools/mkimage.py
	$(PYTHON) tools/mkimage.py $(BUILD)/boot.bin $(BUILD)/kernel.bin $@ --volume A $(PROGRAM_FLAGS)

$(BUILD)/myscreen-c.img: $(BUILD)/boot.bin $(BUILD)/kernel.bin $(PROGRAMS) tools/mkimage.py
	$(PYTHON) tools/mkimage.py $(BUILD)/boot.bin $(BUILD)/kernel.bin $@ --volume C $(PROGRAM_FLAGS)

run: all
	$(QEMU) -m 16M \
		-drive file=$(BUILD)/myscreen.img,format=raw,if=floppy,index=0 \
		-drive file=$(BUILD)/myscreen-c.img,format=raw,if=ide,index=0 \
		-boot order=a

run-c: all
	$(QEMU) -m 16M \
		-drive file=$(BUILD)/myscreen.img,format=raw,if=floppy,index=0 \
		-drive file=$(BUILD)/myscreen-c.img,format=raw,if=ide,index=0 \
		-boot order=c

run-installer: all
	$(QEMU) -m 16M \
		-drive file=$(BUILD)/myscreen-install-1.img,format=raw,if=floppy,index=0 \
		-drive file=$(BUILD)/myscreen-c.img,format=raw,if=ide,index=0 \
		-boot order=a

clean:
	rm -rf $(BUILD)
