# 第三方声明

根目录的 [LICENSE](LICENSE) 适用于 LL-mixed 的原创内容。第三方代码、字体、构建工具和其他依赖保留各自的许可及版权声明。旧版本已经授予的许可保持不变。

## 内置渲染资源

下列资源位于 `shared/render/`。各组件及其内嵌依赖的上游声明继续适用。

### MIT License

- [Marked 12.0.2](https://github.com/markedjs/marked/blob/v12.0.2/LICENSE.md)（`marked.min.js`）
  - Copyright (c) 2018+, MarkedJS (https://github.com/markedjs/)
  - Copyright (c) 2011-2018, Christopher Jeffrey (https://github.com/chjj/)
- [KaTeX 0.16.10](https://github.com/KaTeX/KaTeX/blob/v0.16.10/LICENSE)（`katex/katex.min.js`、`katex/katex.min.css`）
  - Copyright (c) 2013-2020 Khan Academy and other contributors
- [Mermaid 11.15.0](https://github.com/mermaid-js/mermaid/blob/mermaid@11.15.0/LICENSE)（`mermaid.min.js`）
  - Copyright (c) 2014 - 2022 Knut Sveidqvist

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

### Markdown（随 Marked 提供的声明）

Copyright © 2004, John Gruber
http://daringfireball.net/
All rights reserved.

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

* Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
* Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
* Neither the name “Markdown” nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

This software is provided by the copyright holders and contributors “as is” and any express or implied warranties, including, but not limited to, the implied warranties of merchantability and fitness for a particular purpose are disclaimed. In no event shall the copyright owner or contributors be liable for any direct, indirect, incidental, special, exemplary, or consequential damages (including, but not limited to, procurement of substitute goods or services; loss of use, data, or profits; or business interruption) however caused and on any theory of liability, whether in contract, strict liability, or tort (including negligence or otherwise) arising in any way out of the use of this software, even if advised of the possibility of such damage.

### [highlight.js 11.9.0](https://github.com/highlightjs/highlight.js/blob/11.9.0/LICENSE)（`highlight.min.js`）

BSD 3-Clause License

Copyright (c) 2006, Ivan Sagalaev.
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

* Redistributions of source code must retain the above copyright notice, this
  list of conditions and the following disclaimer.

* Redistributions in binary form must reproduce the above copyright notice,
  this list of conditions and the following disclaimer in the documentation
  and/or other materials provided with the distribution.

* Neither the name of the copyright holder nor the names of its
  contributors may be used to endorse or promote products derived from
  this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

### KaTeX 字体

`katex/fonts/*.woff2` 采用 [SIL Open Font License 1.1](https://openfontlicense.org/open-font-license-official-text/)。保留字体名称见各字体文件的内嵌声明。

- Copyright (c) 2009-2010, Design Science, Inc. (www.mathjax.org)
- Copyright (c) 2014-2018 Khan Academy (www.khanacademy.org)

## 构建工具与元数据

- Android 的 Gradle Wrapper（`android/gradlew`、`android/gradlew.bat`、`android/gradle/wrapper/gradle-wrapper.jar`）沿用 [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0)。
- Linux 的 [AppStream 元数据](linux/data/com.mdreader.MDreader.metainfo.xml)沿用 [CC0-1.0](https://creativecommons.org/publicdomain/zero/1.0/)。应用本身的许可由 `project_license` 标明。
