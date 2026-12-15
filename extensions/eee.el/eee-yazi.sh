#!/usr/bin/env bash

cat /dev/null >/tmp/ee-yazi.tmp
yazi "$1" --chooser-file=/tmp/ee-yazi.tmp # 添加双引号，可以正确处理有空格的文件路径
cat /tmp/ee-yazi.tmp
