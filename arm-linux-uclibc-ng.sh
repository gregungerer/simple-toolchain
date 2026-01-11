#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
#
# arm-linux-uclibc-ng.sh -- build standard multilibed toolchain
#
# (C) Copyright 2022-2026, Greg Ungerer (gerg@kernel.org)
#
# This script carries out a simple build of an arm-linux toolchain for
# the ARM architecture built around the uClibc-ng C-library.
#
# This is designed to be a complete, basic and simple toolchain.
# It builds the normal gcc and g++ tools and the full standard uClibc
# C-library and C++ stdlib.
#

CPU=arm
TARGET=arm-linux-uclibceabi

BINUTILS_VERSION=2.45.1
GCC_VERSION=15.2.0
GDB_VERSION=16.3
UCLIBC_NG_VERSION=1.0.55
LINUX_VERSION=6.18

BINUTILS_URL=https://ftp.gnu.org/gnu/binutils/binutils-${BINUTILS_VERSION}.tar.xz
GCC_URL=https://ftp.gnu.org/gnu/gcc/gcc-${GCC_VERSION}/gcc-${GCC_VERSION}.tar.xz
GDB_URL=https://ftp.gnu.org/gnu/gdb/gdb-${GDB_VERSION}.tar.xz
UCLIBC_NG_URL=http://downloads.uclibc-ng.org/releases/${UCLIBC_NG_VERSION}/uClibc-ng-${UCLIBC_NG_VERSION}.tar.xz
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

add_multilibs()
{
	( echo "# Add multilib variations for arm v7 and v8 a-profiles"
	  echo "MULTILIB_REQUIRED += marm/march=armv7-a/mfloat-abi=soft"
	  echo "MULTILIB_REQUIRED += marm/march=armv7-a+fp/mfloat-abi=hard"
	  echo "MULTILIB_REQUIRED += marm/march=armv7-a+fp/mfloat-abi=softfp"
	  echo "MULTILIB_REQUIRED += marm/march=armv7-a+simd/mfloat-abi=hard"
	  echo "MULTILIB_REQUIRED += marm/march=armv7-a+simd/mfloat-abi=softfp"
	  echo "MULTILIB_REQUIRED += marm/march=armv7ve+simd/mfloat-abi=hard"
	  echo "MULTILIB_REQUIRED += marm/march=armv7ve+simd/mfloat-abi=softfp"
	  echo "MULTILIB_REQUIRED += marm/march=armv8-a/mfloat-abi=soft"
	  echo "MULTILIB_REQUIRED += marm/march=armv8-a+simd/mfloat-abi=hard"
	  echo "MULTILIB_REQUIRED += marm/march=armv8-a+simd/mfloat-abi=softfp"
	) >> gcc/config/arm/t-multilib
}

build_gcc_pass1()
{
	echo "BUILD: building gcc-${GCC_VERSION} PASS 1"
	fetch_file ${GCC_URL}

	tar xvJf downloads/gcc-${GCC_VERSION}.tar.xz
	mv gcc-${GCC_VERSION} gcc-${GCC_VERSION}.pass1
	cd gcc-${GCC_VERSION}.pass1

	add_multilibs
	patch -p1 -R < ../patches/gcc-Use-__builtin_trap-for-abort-if-inhibit_libc.patch

	contrib/download_prerequisites
	mkdir ${TARGET}
	cd ${TARGET}
	../configure --target=${TARGET} \
		--prefix=${TOOLCHAIN} \
		--enable-multilib \
		--with-multilib-list=aprofile \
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

build_uClibc()
{
	MULTILIB_DIR=$1
	MULTILIB_FLAGS=$2
	FPU=$3

	BUILDDIR=$(echo uClibc-ng-${UCLIBC_NG_VERSION}.${MULTILIB_DIR} | tr '/' '+')

	echo "BUILD: building uClibc-${UCLIBC_NG_VERSION} ($MULTILIB_DIR/$MULTILIB_FLAGS/$FPU)"
	fetch_file ${UCLIBC_NG_URL}

	tar xvJf downloads/uClibc-ng-${UCLIBC_NG_VERSION}.tar.xz
	mv uClibc-ng-${UCLIBC_NG_VERSION} ${BUILDDIR}

	cp configs/uClibc-ng-${UCLIBC_NG_VERSION}-${CPU}.config ${BUILDDIR}/.config
	cd ${BUILDDIR}

	patch -p1 < ../patches/uClibc-ng-fix-thumb-start.patch

	TOOLCHAIN_ESCAPED=$(echo ${TOOLCHAIN}/${TARGET} | sed 's/\//\\\//g')
	MULTILIB_DIR_ESCAPED=$(echo ${MULTILIB_DIR} | sed 's/\//\\\//g')

	sed -i "s/^KERNEL_HEADERS=.*\$/KERNEL_HEADERS=\"${TOOLCHAIN_ESCAPED}\/include\"/" .config
	sed -i "s/^RUNTIME_PREFIX=.*\$/RUNTIME_PREFIX=\"${TOOLCHAIN_ESCAPED}\"/" .config
	sed -i "s/^DEVEL_PREFIX=.*\$/DEVEL_PREFIX=\"${TOOLCHAIN_ESCAPED}\"/" .config
	sed -i "s/^MULTILIB_DIR=.*\$/MULTILIB_DIR=\"lib\/${MULTILIB_DIR_ESCAPED}\"/" .config
	sed -i "s/^UCLIBC_EXTRA_CFLAGS=.*\$/UCLIBC_EXTRA_CFLAGS=\"${MULTILIB_FLAGS}\"/" .config
	if [ "$FPU" != "yes" ] ; then
		sed -i "s/^UCLIBC_HAS_FPU=.*\$/# UCLIBC_HAS_FPU is not set/" .config
	fi

	make oldconfig CROSS=${TARGET}- TARGET_ARCH=${CPU} < /dev/null
	make -j${NCPU} install CROSS=${TARGET}- TARGET_ARCH=${CPU} || exit 1
	cd ../
}

build_gcc_pass2()
{
	echo "BUILD: building gcc-${GCC_VERSION} PASS 2"
	fetch_file ${GCC_URL}

	tar xvJf downloads/gcc-${GCC_VERSION}.tar.xz
	mv gcc-${GCC_VERSION} gcc-${GCC_VERSION}.pass2
	cd gcc-${GCC_VERSION}.pass2

	add_multilibs
	patch -p1 -R < ../patches/gcc-Use-__builtin_trap-for-abort-if-inhibit_libc.patch

	contrib/download_prerequisites
	mkdir ${TARGET}
	cd ${TARGET}
	../configure --target=${TARGET} \
		--prefix=${TOOLCHAIN} \
		--enable-multilib \
		--with-multilib-list=aprofile \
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
	tar cvJf ../${TARGET}-ng-${DATE}.tar.xz *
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
	rm -rf uClibc-ng-${UCLIBC_NG_VERSION}*
	rm -rf toolchain
	exit 0
fi
if [ "$#" != 0 ]
then
	echo "usage: arm-linux-uclibc-ng.sh [clean]"
	exit 1
fi

build_binutils
build_gcc_pass1
build_linux_headers
build_uClibc "" "" yes
build_uClibc arm/v5te/hard "-marm -march=armv5te+fp -mfloat-abi=hard" yes
build_uClibc arm/v5te/softfp "-marm -march=armv5te+fp -mfloat-abi=soft" no
build_uClibc arm/v7-a/nofp "-marm -march=armv7-a -mfloat-abi=soft" no
build_uClibc arm/v7-a+fp/softfp "-marm -march=armv7-a+fp -mfloat-abi=soft" no
build_uClibc arm/v7-a+fp/hard "-marm -march=armv7-a+fp -mfloat-abi=hard" yes
build_uClibc arm/v7-a+simd/softfp "-marm -march=armv7-a+simd -mfloat-abi=soft" no
build_uClibc arm/v7-a+simd/hard "-marm -march=armv7-a+simd -mfloat-abi=hard" yes
build_uClibc arm/v7ve+simd/softfp "-marm -march=armv7ve+simd -mfloat-abi=soft" no
build_uClibc arm/v7ve+simd/hard "-marm -march=armv7ve+simd -mfloat-abi=hard" yes
build_uClibc arm/v8-a/nofp "-marm -march=armv8-a -mfloat-abi=soft" no
build_uClibc arm/v8-a+simd/softfp "-marm -march=armv8-a+simd -mfloat-abi=soft" no
build_uClibc arm/v8-a+simd/hard "-marm -march=armv8-a+simd -mfloat-abi=hard" yes
build_uClibc thumb/nofp "-mthumb -mfloat-abi=soft" no
build_uClibc thumb/v7/nofp "-mthumb -march=armv7 -mfloat-abi=soft" no
build_uClibc thumb/v7+fp/softfp "-mthumb -march=armv7+fp -mfloat-abi=soft" no
build_uClibc thumb/v7+fp/hard "-mthumb -march=armv7+fp -mfloat-abi=hard" yes
build_uClibc thumb/v7-r+fp.sp/softfp "-mthumb -march=armv7-r+fp.sp -mfloat-abi=soft" no
build_uClibc thumb/v7-r+fp.sp/hard "-mthumb -march=armv7-r+fp.sp -mfloat-abi=hard" yes
build_uClibc thumb/v7-a/nofp "-mthumb -march=armv7-a -mfloat-abi=soft" no
build_uClibc thumb/v7-a+fp/softfp "-mthumb -march=armv7-a+fp -mfloat-abi=soft" no
build_uClibc thumb/v7-a+fp/hard "-mthumb -march=armv7-a+fp -mfloat-abi=hard" yes
build_uClibc thumb/v7-a+simd/softfp "-mthumb -march=armv7-a+simd -mfloat-abi=soft" no
build_uClibc thumb/v7-a+simd/hard "-mthumb -march=armv7-a+simd -mfloat-abi=hard" yes
build_uClibc thumb/v7ve+simd/softfp "-mthumb -march=armv7ve+simd -mfloat-abi=soft" no
build_uClibc thumb/v7ve+simd/hard "-mthumb -march=armv7ve+simd -mfloat-abi=hard" yes
build_uClibc thumb/v8-a/nofp "-mthumb -march=armv8-a -mfloat-abi=soft" no
build_uClibc thumb/v8-a+simd/softfp "-mthumb -march=armv8-a+simd -mfloat-abi=soft" no
build_uClibc thumb/v8-a+simd/hard "-mthumb -march=armv8-a+simd -mfloat-abi=hard" yes
build_gcc_pass2
build_gdb
build_package

exit 0
