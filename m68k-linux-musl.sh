#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
#
# m68k-linux-musl.sh -- build standard multi-libed toolchain
#
# (C) Copyright 2022-2025, Greg Ungerer (gerg@kernel.org)
#
# This script carries out a simple build of an m68k-linux toolchain for
# the m68k architecture (including ColdFire) built around the musl
# C-library.
#
# This is designed to be a complete, basic and simple toolchain.
# It builds the normal gcc and g++ tools and the full standard musl
# C-library and c++ stdlib.
#

CPU=m68k
TARGET=m68k-linux-musl

BINUTILS_VERSION=2.45.1
GCC_VERSION=15.2.0
GDB_VERSION=16.3
MUSL_VERSION=1.2.5
LINUX_VERSION=6.18

BINUTILS_URL=https://ftp.gnu.org/gnu/binutils/binutils-${BINUTILS_VERSION}.tar.xz
GCC_URL=https://ftp.gnu.org/gnu/gcc/gcc-${GCC_VERSION}/gcc-${GCC_VERSION}.tar.xz
GDB_URL=https://ftp.gnu.org/gnu/gdb/gdb-${GDB_VERSION}.tar.xz
MUSL_URL=https://musl.libc.org/releases/musl-${MUSL_VERSION}.tar.gz
LINUX_URL=https://www.kernel.org/pub/linux/kernel/v6.x/linux-${LINUX_VERSION}.tar.xz

ROOTDIR=$(pwd)
TOOLCHAIN=${ROOTDIR}/toolchain/usr/local

DATE=`date +%Y%m%d`

NCPU=$(grep -c processor /proc/cpuinfo 2> /dev/null)
[ -z "$NCPU" ] && NCPU=1

PATH=${TOOLCHAIN}/bin:${PATH}

fetch_file()
{
	URL=$1
	PACKAGE=$(basename ${URL})
	mkdir -p downloads
	if [ ! -f downloads/${PACKAGE} ]
	then
		echo "BUILD: fetching ${PACKAGE}"
		cd downloads
		wget ${URL}
		cd ../
	fi
}

build_binutils()
{
	echo "BUILD: building binutils-${BINUTILS_VERSION}"
	fetch_file ${BINUTILS_URL}

	tar xvJf downloads/binutils-${BINUTILS_VERSION}.tar.xz
	cd binutils-${BINUTILS_VERSION}
	./configure --target=${TARGET} --prefix=${TOOLCHAIN}
	make -j${NCPU} || exit 1
	make install || exit 1
	cd ../
}

build_gcc_pass1()
{
	echo "BUILD: building gcc-${GCC_VERSION} PASS 1"
	fetch_file ${GCC_URL}

	tar xvJf downloads/gcc-${GCC_VERSION}.tar.xz
	mv gcc-${GCC_VERSION} gcc-${GCC_VERSION}.pass1
	cd gcc-${GCC_VERSION}.pass1

	patch -p1 < ../patches/gcc-enable-coldfire.patch

	contrib/download_prerequisites
	mkdir ${TARGET}
	cd ${TARGET}
	../configure --target=${TARGET} \
		--prefix=${TOOLCHAIN} \
		--enable-multilib \
		--disable-shared \
		--disable-libssp \
		--disable-threads \
		--disable-libmudflap \
		--disable-libgomp \
		--disable-libatomic \
		--disable-libsanitizer \
		--disable-libquadmath \
		--disable-libmpx \
		--without-headers \
		--with-system-zlib \
		--enable-languages=c
	make -j${NCPU} || exit 1
	make install || exit 1
	cd ../..
}

build_linux_headers()
{
	echo "BUILD: building linux-${LINUX_VERSION} headers"
	fetch_file ${LINUX_URL}

	tar xvJf downloads/linux-${LINUX_VERSION}.tar.xz
	cd linux-${LINUX_VERSION}

	make ARCH=${CPU} defconfig
	make ARCH=${CPU} headers_install || exit 1
	cp -a usr/include ${TOOLCHAIN}/${TARGET}/
	find ${TOOLCHAIN}/${TARGET}/include -name ".*.cmd" | xargs rm
	cd ../
}

build_musl()
{
	MULTILIB_DIR=$1
	MULTILIB_FLAGS=$2
	BUILDDIR=$(echo musl-${MUSL_VERSION}.${MULTILIB_DIR} | tr '/' '+')

	echo "BUILD: building musl-${MUSL_VERSION} ($MULTILIB_DIR/$MULTILIB_FLAGS)"
	fetch_file ${MUSL_URL}

	tar xvzf downloads/musl-${MUSL_VERSION}.tar.gz
	mv musl-${MUSL_VERSION} ${BUILDDIR}
	cd ${BUILDDIR}

	patch -p1 < ../patches/musl-1.2.5-coldfire.patch

	./configure ARCH=${ARCH} CROSS_COMPILE=${TARGET}- CFLAGS="${MULTILIB_FLAGS}" --prefix=${TOOLCHAIN}/${TARGET} --libdir=${TOOLCHAIN}/${TARGET}/lib/${MULTILIB_DIR}
	make -j${NCPU} || exit 1
	make install || exit 1
	cd ../
}

build_gcc_pass2()
{
	echo "BUILD: building gcc-${GCC_VERSION} PASS 2"
	fetch_file ${GCC_URL}

	tar xvJf downloads/gcc-${GCC_VERSION}.tar.xz
	mv gcc-${GCC_VERSION} gcc-${GCC_VERSION}.pass2
	cd gcc-${GCC_VERSION}.pass2

	patch -p1 < ../patches/gcc-enable-coldfire.patch

	contrib/download_prerequisites
	mkdir ${TARGET}
	cd ${TARGET}
	../configure --target=${TARGET} \
		--prefix=${TOOLCHAIN} \
		--enable-multilib \
		--disable-libsanitizer \
		--with-system-zlib \
		--enable-languages=c,c++
	make -j${NCPU} || exit 1
	make install || exit 1
	cd ../..
}

build_gdb()
{
	echo "BUILD: building gdb-${GDB_VERSION}"
	fetch_file ${GDB_URL}

	tar xvJf downloads/gdb-${GDB_VERSION}.tar.xz
	cd gdb-${GDB_VERSION}
	./configure --target=${TARGET} --prefix=${TOOLCHAIN}
	make -j${NCPU} || exit 1
	make install || exit 1
	cd ../
}

build_package()
{
	strip ${TOOLCHAIN}/bin/*
	strip ${TOOLCHAIN}/libexec/gcc/${TARGET}/${GCC_VERSION}/c*
	strip ${TOOLCHAIN}/libexec/gcc/${TARGET}/${GCC_VERSION}/lt*
	strip ${TOOLCHAIN}/${TARGET}/bin/*

	cd ${ROOTDIR}/toolchain
	tar cvJf ../${TARGET}-${DATE}.tar.xz *
	cd ../
}

#
# Do the real work.
#
if [ "$1" = "clean" ]
then
	rm -rf binutils-${BINUTILS_VERSION}
	rm -rf gcc-${GCC_VERSION}.pass1
	rm -rf gcc-${GCC_VERSION}.pass2
	rm -rf gdb-${GDB_VERSION}
	rm -rf linux-${LINUX_VERSION}
	rm -rf musl-${MUSL_VERSION}*
	rm -rf toolchain
	exit 0
fi
if [ "$#" != 0 ]
then
	echo "usage: m68k-linux-musl.sh [clean]"
	exit 1
fi

build_binutils
build_gcc_pass1
build_linux_headers
build_musl m68040 "-m68040"
build_musl m68060 "-m68060"
build_musl m5475 "-mcpu=5475"
build_musl m54455 "-mcpu=54455 -msoft-float"
build_musl "" ""
build_gcc_pass2
build_gdb
build_package

exit 0
