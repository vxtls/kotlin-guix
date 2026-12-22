;;; Gradle packages needed for the Kotlin 1.1.x bootstrap chain.

(use-modules (guix build utils)
             (guix build-system gnu)
             (guix utils)
             (guix svn-download)
             (gnu packages ncurses)
             (gnu packages python)
             ((gnu packages ruby-xyz) #:select (ruby-asciidoctor))
             ((findbugs) #:select (java-findbugs-2.0.1))
             ((scala-build) #:select (zinc-0.3.15)))

(define gradle-zinc-maven
  (package
    (inherit zinc-0.3.15)
    (name "gradle-zinc-maven")
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list #:modules '((guix build utils))
           #:builder
           #~(begin
               (use-modules (guix build utils))
               (invoke (search-input-file %build-inputs "/bin/python3")
                       #$(local-file "zinc-maven.py")
                       #$(file-append zinc-0.3.15 "/lib")
                       (string-append #$output "/lib/m2")))))
    (inputs (list zinc-0.3.15))
    (native-inputs (list python-minimal))
    (synopsis "Zinc and sbt compiler libraries in Maven layout")
    (description "This package stages Gradle's Scala compiler dependencies
from the source-built Zinc distribution in an offline Maven repository.")))

(define gradle-ncurses-abi5
  (package
    (inherit ncurses)
    (name "gradle-ncurses-abi5")
    (arguments
     (substitute-keyword-arguments (package-arguments ncurses)
       ((#:configure-flags flags)
        #~(append (delete "--enable-widec" #$flags)
                  '("--disable-widec" "--with-abi-version=5")))
       ((#:phases phases)
        #~(modify-phases #$phases
            ;; This phase creates aliases for the wide-character ABI 6 build.
            (delete 'post-install)))))))

(define gradle-x86-jni-headers
  (with-parameters ((%current-system "x86_64-linux"))
    (computed-file "gradle-x86-jni-headers"
      (with-imported-modules '((guix build utils))
        #~(begin
            (use-modules (guix build utils))
            (copy-recursively (string-append #$icedtea-8:jdk "/include")
                              #$output))))))

(define (gradle-native-platform-linux architecture suffix curses)
  (let* ((platform (string-append "linux-" architecture suffix))
         (artifact (string-append "native-platform-" platform))
         (library (if curses "libnative-platform-curses.so"
                      "libnative-platform.so"))
         (base (@@ (gradle) java-native-plafform-0.14-base))
         ;; The JNI declarations are shared by both x86 architectures.
         (headers (with-parameters ((%current-system "x86_64-linux"))
                    (@@ (gradle) java-native-platform-0.14/java-only))))
    (package
      (inherit base)
      (name (string-append "java-" artifact))
      (build-system gnu-build-system)
      (arguments
       (list #:tests? #f
             #:phases
             #~(modify-phases %standard-phases
                 (delete 'configure)
                 (replace 'build
                   (lambda* (#:key inputs #:allow-other-keys)
                     (let* ((jni-headers #$gradle-x86-jni-headers)
                            (curses #$(and curses #t))
                            (curses-lib
                             (and curses
                                  (dirname
                                   (search-input-file inputs "/lib/libncurses.so"))))
                            (resource (string-append
                                       "net/rubygrapefruit/platform/"
                                       #$platform "/" #$library)))
                       (mkdir-p (dirname resource))
                       (apply invoke "g++"
                              "-shared" "-fPIC" "-O2" "-D_FILE_OFFSET_BITS=64"
                              "-I" jni-headers
                              "-I" (string-append jni-headers "/linux")
                              "-I" (string-append #$headers "/include")
                              "-I" "src/shared/headers"
                              (string-append "-Wl,-soname," #$library)
                              "-o" resource
                              (append
                               (find-files "src/shared/cpp" "\\.cpp$")
                               (find-files (if curses "src/curses/cpp" "src/main/cpp")
                                           "\\.cpp$")
                               (if curses
                                   (list (string-append "-L" curses-lib)
                                         (string-append "-Wl,-rpath," curses-lib)
                                         "-lncurses")
                                   '())))
                       (invoke "strip" "--strip-unneeded" resource)
                       (utime resource 315532800 315532800)
                       ;; Keep ELF store references visible to the Guix scanner.
                       (invoke "zip" "-0" "-X" (string-append #$artifact ".jar")
                               resource))))
                 (replace 'install
                   (lambda _
                     (install-file (string-append #$artifact ".jar")
                                   (string-append #$output "/share/java")))))))
      (native-inputs (list zip))
      (inputs (if curses (list curses) '())))))

(define gradle-native-platform-linux-amd64-ncurses5
  (gradle-native-platform-linux "amd64" "-ncurses5" gradle-ncurses-abi5))

(define %gradle-native-platform-linux-i386
  (list (gradle-native-platform-linux "i386" "" #f)
        (gradle-native-platform-linux "i386" "-ncurses5" gradle-ncurses-abi5)
        (gradle-native-platform-linux "i386" "-ncurses6" ncurses)))

(define gradle-native-platform-linux-libraries
  (package
    (name "gradle-native-platform-linux-libraries")
    (version "0.14")
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list #:modules '((guix build utils))
           #:builder
           #~(begin
               (use-modules (guix build utils))
               (let ((directory (string-append #$output "/share/java")))
                 (mkdir-p directory)
                 (for-each
                  (lambda (package)
                    (for-each (lambda (jar)
                                (symlink jar (string-append directory "/"
                                                            (basename jar))))
                              (find-files (string-append package "/share/java")
                                          "\\.jar$")))
                  (list #$gradle-native-platform-linux-amd64-ncurses5
                        #$@(map (lambda (package)
                                  (with-parameters ((%current-system "i686-linux"))
                                    package))
                                %gradle-native-platform-linux-i386)))))))
    (home-page "https://github.com/gradle/native-platform/")
    (synopsis "Additional Linux native-platform JNI libraries for Gradle")
    (description "This package supplies the native-platform libraries for
Linux i386 and Linux amd64 with ncurses ABI 5.")
    (license license:asl2.0)))

(define %gradle-kotlin-dsl-0.11.1-version "0.11.1")
(define %gradle-kotlin-dsl-0.11.1-sha256
  "0qhaya34h0za4smdf7b5di7msjs8zyyp45w4kqc31m9jfpcsx98s")
(define %jmh-gradle-plugin-0.4.4-version "0.4.4")
(define %jmh-gradle-plugin-0.4.4-sha256
  "1iqdpapdpprg3m1dnqqr9ad7jzi94319lqgz1ngi9qv082r700a2")
(define %groovy-2.4.1-version "2.4.1")
(define %groovy-2.4.1-sha256
  "0v7kj2l5w2yjs3ly3206psph1lsbr1lra0vgjn3dvbacg4nrl9jx")
(define %groovy-2.4.12-version "2.4.12")
(define %groovy-2.4.12-sha256
  "1sv7xnhs2gryhn17bklhb49d9cmzp9xqnxvjs3fan0rj1gc9xi81")
(define %spock-1-0-sha256
  "1pb1mvkjrv0c8nk99sh98fi33xr39qc3lhvfmbzr15rma25ki6jz")
(define %gradle-4.2.1-version "4.2.1")
(define %gradle-4.2.1-sha256
  "0f9036lqr4knbs0ilrm9i75ji8r9j8bxig42dli4x1gahwa22zar")
(define %gradle-4.2.1-commit
  "a88ebd6be7840c2e59ae4782eb0f27fbe3405ddf")
(define %gradle-4.2.1-kotlin-version "1.1.4-3")
(define %requirejs-optimizer-2.1.9-version "2.1.9")
(define %requirejs-optimizer-2.1.9-sha256
  "1sz0jmzbv4p0z1862m5l4vjsxsajg1p1caq4ap9igmv4cya3kcz7")
(define %sizzle-1.10.16-version "1.10.16")
(define %sizzle-1.10.16-sha256
  "1ps15yz8jrvkrcplnlr9g5nfr6ycxm6gi8i2sxr0d951kakw6pnj")
(define %jquery-1.11.0-version "1.11.0")
(define %jquery-1.11.0-sha256
  "0xq4dlzxks6iw9kk2di04ykkx9d1smzp0dpi5xbmrl49p8nq4siy")
(define %ubuntu-font-family-0.83-sha256
  "1kwfsvqkkh0928mf75md37g150hs46wqnhzgkzqm5mbga91b78k1")
(define %ant-1.9.6-sha256
  "1396wflczyxjxl603dhxjvd559f289lha9y2f04f71c7hapjl3am")
(define %jansi-1.14-sha256
  "155sdszpv0f0a0rjb6nw7bnl7kgprckjk354c3n695g4wp5lg7ld")
(define %commons-compress-1.14-sha256
  "1msfjbknfgx78j96fsiqk44r45plz10x9sw88flrpf3yaf4d3br1")
(define %commons-codec-1.6-sha256
  "12rf5frbmwwgm0yb1b0lmn026nidc5jd6bnnpvc5h6yg31hw4yxf")
(define %bouncycastle-1.57-sha256
  "04dj360asala4c4srgncd1d49xbq77k8a5nk5akwl7fx8f0r97kf")
(define %gson-2.7-sha256
  "0b3f559xq2lqpyjbdigk12wyblc2r4inq25jg3yjz75mnviqzzhr")
(define %log4j-1.2.12-sha256
  "07llcv41vbgz7cf9ih26pb7wdwxlxgs2kx3j21vlhhn43m946l72")
(define %commons-logging-1.1-sha256
  "1yn570r0ilrw80nq09fcyy3l50fn1vb6v3b1rsc0gmdk58zpvajn")
(define %xbean-3.4-sha256
  "11zfwwv8vx3yz1s7p7da0rc8da0c5q2lwqwki01c5jk11fzly83a")
(define %jsch-0.1.54-sha256
  "029rdddyq1mh3ghryh3ki99kba1xkf1d1swjv2vi6lk6zzjy2wdb")
(define %plexus-utils-2.0.6-sources-sha256
  "10f6a32nla06xdxgq8qbrhf9a3n1v5kk1mk3i3l9w8v748hc8y1k")
(define %plexus-interpolation-1.14-sources-sha256
  "045nz83f0kfrirs4glfkjil7lgkx8ipcf9c6ignlvimkwgiqhp81")
(define %plexus-component-annotations-1.5.5-sources-sha256
  "1rk96ihszgrhbbs0wic0cr2lm2x2ggr7gjkldgahlkihaz9nhxsj")
(define %plexus-container-default-1.5.5-sources-sha256
  "0m6bq0v3fpaiwx30y7qib17xs23z0007sbl04am40fqswr08rdcc")
(define %plexus-classworlds-2.4-sources-sha256
  "1ygfxc87k5zb7d6qkqapnj01krk5cf6gjrs69a584p8db85vhj99")
(define %plexus-sec-dispatcher-1.3-sources-sha256
  "0ja8a4glxg1yq6way0fzcai3w3pxc9rwshmw8jhvxzwajsica6a1")
(define %wagon-provider-api-2.4-sources-sha256
  "0vv05li4pw71ic6vrnxdan9kfsr4dgp31jdqi345gmkx7xcx2j45")
(define %wagon-file-2.4-sources-sha256
  "1i9j6sm8xl3vzzln5b2ldmg0mmdn71n51l0hdcpvi02yqzkiw8mc")
(define %wagon-http-shared4-2.4-sources-sha256
  "1nim2xk5rags7hnb0x8pqagifhlir9vm7s5a1p6z9s94p19wdi24")
(define %wagon-http-2.4-sources-sha256
  "0236asfarf04kbc8n1i1ai1q532slipslycxm0325h9x647xjcbp")
(define %aether-connector-wagon-1.13.1-sources-sha256
  "16ciir1g8s62l29hpfpjq7l2wczy7hbb4a8qcs06rwv2jd0p2dnd")
(define %jatl-0.2.2-sources-sha256
  "1v8cism1j4zlcq9zadbf9hrp1qcvcb0qk1870p9f46hyxx1z4jmc")
(define %httpcore-4.4.4-sources-sha256
  "0ab1p8mm772xi4j10mrqkhi26x5qwqr9rdwazdj3kbj8kqc1g2mz")
(define %httpclient-4.4.1-sources-sha256
  "026mp910mwdx8jnnnzp5g5f51959bxx6cdfzh1h4sc9h2549syzn")
(define %jcifs-1.3.17-sources-sha256
  "0y73lkksfsh5r4kqmal6jjpq5ykc915yjhhr1v26rz292f737gba")
(define %nekohtml-1.9.14-sources-sha256
  "1n891ds5awh8w4c951ddpvlvs4hmvvx6kcb58kzpc0lk0i1lcy7k")
(define %xerces-2.9.1-sha256
  "14h5jp58999f0rg4mkyab015hkgsxa8n6cx53ia0sjialxi01bqk")
(define %jackson-core-2.6.6-sha256
  "0g4a7f280ka8g1z3xjpasxbq7z2n8m8q9jhqx8yjrg7fm5kb2i9w")
(define %jackson-annotations-2.6.6-sha256
  "1y01crw53awj47fj820n6949l87x6nv6rvbw5nmbhwg2pydkkyjb")
(define %jackson-databind-2.6.6-sha256
  "0yn2absq5j9iqgqva53980zlv7a9cp2aia88xm01h9r1zg9q9hy6")
(define %jackson-dataformat-cbor-2.6.6-sources-sha256
  "087rvjbcl2ghazaidxxdjarp2v532f0k9i4b5bxirzf0aapyc7qh")
(define %joda-time-2.8.2-sha256
  "1qbygdcagxhx4065771cwqm2hz7314m4gjbkka0yxddzn4wmg4qk")
(define %aws-java-sdk-core-1.11.6-sources-sha256
  "0w776ag0i29ib7s3bvrziqqf26s8k78hx5qar4wfim9y734vv8jq")
(define %aws-java-sdk-kms-1.11.6-sources-sha256
  "11l0hl7vsdwyrkhypzaj7p8r1xxmsdb287ij4qwl7567knvpvhrz")
(define %aws-java-sdk-s3-1.11.6-sources-sha256
  "1gr50jqxn4d6va386cvix6hwn0qskn1jf6ar7vpd76j27mbpvrxk")
(define %testng-6.3.1-sources-sha256
  "0qqk5kq5hlb92cg4z5gwp65zl1x6ydncm4hixsmzsx26pznm9d4k")
(define %jcommander-1.12-sources-sha256
  "1aqky80ir0mvjmaq3b6wnqhakzfv9gr0m14z8lsiay479pd2vjzw")
(define %snakeyaml-1.6-sources-sha256
  "0ymqbayg7rvjlc2r989y88vlb2hchz7hv35lwzckyl5j2id680m8")
(define %google-http-client-1.22.0-sources-sha256
  "1fl05y7yf852g8p07z4jmkz8sd3pw66zk2i4qbw4rs034bnw1a3x")
(define %google-http-client-jackson2-1.22.0-sources-sha256
  "03x0pa84c7z6jvyqv8x2amhqxgfx6nyhkvcscr5d4wj501cl523n")
(define %google-oauth-client-1.22.0-sources-sha256
  "1fysfwwlkmhvvz8y0m5g51jzdwkhmbank5akmz58pc3g91p8kqph")
(define %google-api-client-1.22.0-sources-sha256
  "0jlqfvr8mzcgrik7w9asv0k1fdga0yym5cr356sd7rv435s2kmfn")
(define %google-api-services-storage-v1-rev78-1.22.0-sources-sha256
  "1fvm5kmx3jlawkv94ssnayyp0sw1si0r42yq1jdbl1iqjikxh6kl")
(define %maven-3.0.4-sha256
  "1w9yjqhb753hflj1044xkay4c3q28npnrng2328mrak1rfz1w0a0")

(define make-apache-parent-pom
  (module-ref (resolve-module '(gnu packages maven-parent-pom))
              'make-apache-parent-pom))
(define make-apache-commons-parent-pom
  (module-ref (resolve-module '(gnu packages maven-parent-pom))
              'make-apache-commons-parent-pom))
(define tar-package
  (module-ref (resolve-module '(gnu packages base)) 'tar))
(define font-lato-package
  (module-ref (resolve-module '(gnu packages fonts)) 'font-lato))
(define maven-3.0-pom-package
  (module-ref (resolve-module '(gnu packages maven)) 'maven-3.0-pom))
(define java-jsoup-package
  (module-ref (resolve-module '(gnu packages web)) 'java-jsoup))

(define* (maven-source-jar-package name group artifact version hash inputs
                                  #:key (encoding "UTF-8")
                                  (exclude-java-files '())
                                  (plexus-metadata? #f))
  (package
    (name name)
    (version version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://repo1.maven.org/maven2/"
                           (string-map
                            (lambda (chr)
                              (if (char=? chr #\.) #\/ chr))
                            group)
                           "/" artifact "/" version "/"
                           artifact "-" version "-sources.jar"))
       (file-name (string-append artifact "-" version "-sources.zip"))
       (sha256
        (base32 hash))))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name ,(string-append artifact ".jar")
       #:source-dir "."
       #:tests? #f                    ; Maven sources jars do not ship tests.
       #:jdk ,icedtea-8
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (add-after 'unpack 'enter-source-jar-root
           (lambda _
             (when (string=? (basename (getcwd)) "META-INF")
               (chdir ".."))
             #t))
         (add-before 'build 'copy-resources
           (lambda _
             (mkdir-p "build/classes")
             (for-each
              (lambda (file)
                (unless (string-suffix? ".java" file)
                  (let ((target (string-append "build/classes/"
                                               (substring file 2))))
                    (mkdir-p (dirname target))
                    (copy-file file target))))
              (filter
               (lambda (file)
                 (not (string-prefix? "./build/" file)))
               (find-files "." ".*")))
             #t))
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let* ((sources (filter
                              (lambda (file)
                                (not (member file ',exclude-java-files)))
                              (find-files "." "\\.java$")))
                    (jars
                     (apply append
                            (map (lambda (input)
                                   (let ((directory (cdr input)))
                                     (if (file-is-directory? directory)
                                         (find-files directory "\\.jar$")
                                         '())))
                                 inputs)))
                    (classpath (string-join jars ":")))
               (unless (null? sources)
                 (apply invoke "javac"
                        "-source" "1.6"
                        "-target" "1.6"
                        "-encoding" ,encoding
                        "-cp" classpath
                        "-d" "build/classes"
                        sources))
               ,@(if plexus-metadata?
                     '((invoke "java" "-cp"
                               (string-append classpath ":build/classes")
                               "org.codehaus.plexus.metadata.PlexusMetadataGeneratorCli"
                               "--source" "."
                               "--output" "build/classes/META-INF/plexus/components.xml"
                               "--classes" "build/classes"
                               "--descriptors" "build/classes/META-INF"))
                     '()))
             (invoke "jar" "cf" ,(string-append artifact ".jar")
                     "-C" "build/classes" ".")
             #t))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let ((share (string-append (assoc-ref outputs "out")
                                         "/share/java")))
               (mkdir-p share)
               (install-file ,(string-append artifact ".jar") share))
             #t)))))
    (inputs inputs)
    (native-inputs
     (if plexus-metadata?
         (list unzip java-plexus-component-metadata)
         (list unzip)))
    (home-page "https://repo1.maven.org/maven2/")
    (synopsis (string-append artifact " source-built jar"))
    (description
     "This package builds an exact Maven Central sources artifact into a jar
for the Gradle 4.2.1 bootstrap repository.")
    (license license:asl2.0)))

(define ubuntu-font-family-0.83
  (package
    (name "ubuntu-font-family")
    (version "0.83")
    (source
     (origin
       (method url-fetch)
       (uri "https://assets.ubuntu.com/v1/0cef8205-ubuntu-font-family-0.83.zip")
       (sha256
        (base32 %ubuntu-font-family-0.83-sha256))))
    (build-system trivial-build-system)
    (arguments
     `(#:modules ((guix build utils))
       #:builder
       (begin
         (use-modules (guix build utils))
         (let ((source (assoc-ref %build-inputs "source"))
               (unzip (search-input-file %build-inputs "/bin/unzip"))
               (out (assoc-ref %outputs "out")))
           (invoke unzip source)
           (mkdir-p (string-append out "/share/fonts/truetype"))
           (for-each
            (lambda (file)
              (install-file file (string-append out "/share/fonts/truetype")))
            (find-files "ubuntu-font-family-0.83" "UbuntuMono-.*\\.ttf$"))))))
    (native-inputs
     (list unzip))
    (home-page "https://design.ubuntu.com/font/")
    (synopsis "Ubuntu Mono font files")
    (description
     "This package provides Ubuntu Mono font files used by the Gradle
documentation CSS.")
    (license (license:non-copyleft "https://ubuntu.com/legal/font-licence"))))

(define gradle-doc-font-artifacts
  (package
    (name "gradle-doc-font-artifacts")
    (version %gradle-4.2.1-version)
    (source #f)
    (build-system trivial-build-system)
    (arguments
     `(#:modules ((guix build utils))
       #:builder
       (begin
         (use-modules (guix build utils))
         (let ((out (assoc-ref %outputs "out"))
               (lato (assoc-ref %build-inputs "font-lato"))
               (ubuntu (assoc-ref %build-inputs "ubuntu-font-family")))
           (define (install-font group artifact version classifier source)
             (let* ((directory
                     (string-append out "/lib/m2/" group "/" artifact "/"
                                    version))
                    (target
                     (string-append directory "/" artifact "-" version "-"
                                    classifier ".ttf")))
               (mkdir-p directory)
               (copy-file source target)))
           (define (lato-font name)
             (string-append lato "/share/fonts/truetype/" name))
           (define (ubuntu-font name)
             (string-append ubuntu "/share/fonts/truetype/" name))
           (install-font "lato" "regular" "6" "v0SdcGFAl2aezM9Vq_aFTQ"
                         (lato-font "Lato-Regular.ttf"))
           (install-font "lato" "regular-italic" "6" "LqowQDslGv4DmUBAfWa2Vw"
                         (lato-font "Lato-Italic.ttf"))
           (install-font "lato" "bold" "6" "DvlFBScY1r-FMtZSYIYoYw"
                         (lato-font "Lato-Bold.ttf"))
           (install-font "lato" "bold-italic" "6"
                         "HkF_qI1x_noxlxhrhMQYEKCWcynf_cDxXwCLxiixG1c"
                         (lato-font "Lato-BoldItalic.ttf"))
           (install-font "ubuntumono" "regular" "3"
                         "ViZhet7Ak-LRXZMXzuAfkZ0EAVxt0G0biEntp43Qt6E"
                         (ubuntu-font "UbuntuMono-R.ttf"))
           (install-font "ubuntumono" "regular-italic" "3"
                         "KAKuHXAHZOeECOWAHsRKA-LrC4Du4e_yfTJ8Ol60xk0"
                         (ubuntu-font "UbuntuMono-RI.ttf"))
           (install-font "ubuntumono" "bold" "3"
                         "ceqTZGKHipo8pJj4molytp_TkvowlIOtbR7ePgFOpF4"
                         (ubuntu-font "UbuntuMono-B.ttf"))
           (install-font "ubuntumono" "bold-italic" "3"
                         "n_d8tv_JOIiYyMXR4eaV9WsGzsqhEorxQDpu60nfWEc"
                         (ubuntu-font "UbuntuMono-BI.ttf"))))))
    (inputs
     (list font-lato-package
           ubuntu-font-family-0.83))
    (home-page "https://gradle.org/")
    (synopsis "Gradle documentation font artifacts")
    (description
     "This package arranges Lato and Ubuntu Mono font files in the artifact
layout expected by Gradle 4.2.1's documentation build.")
    (license (list license:silofl1.1
                   (license:non-copyleft
                    "https://ubuntu.com/legal/font-licence")))))

(define gradle-jansi-native-sources
  (package
    (inherit java-jansi-native)
    (name "gradle-jansi-native-sources")
    (arguments
     (list #:jar-name "jansi-native.jar"
           #:source-dir "src/main/java"
           #:tests? #f
           #:phases
           #~(modify-phases %standard-phases
               (add-after 'build 'generate-native-sources
                 (lambda _
                   (mkdir-p "hawtjni-resources")
                   (invoke "tar" "xf" #$(package-source java-hawtjni)
                           "-C" "hawtjni-resources" "--strip-components=5"
                           "--wildcards" "*/hawtjni-generator/src/main/resources/*")
                   (invoke "java" "-cp"
                           (string-append "hawtjni-resources:" (getenv "CLASSPATH"))
                           "org.fusesource.hawtjni.generator.HawtJNI"
                           "-n" "jansi" "-o" "generated"
                           "-p" "org.fusesource.jansi.internal" "build/classes")))
               (replace 'install
                 (lambda _
                   (copy-recursively "generated" (string-append #$output "/src"))
                   (for-each (lambda (source)
                               (install-file source (string-append #$output "/src")))
                             (find-files "src/main/native-package/src"
                                         "^jansi(_ttyname)?\\.[ch]$"))
                   (copy-recursively "build/classes/org/fusesource/jansi/internal"
                                     (string-append #$output "/classes")))))))
    (propagated-inputs '())
    (inputs (modify-inputs (package-inputs java-hawtjni)
              (prepend java-hawtjni java-geronimo-xbean-asm-util)))))

(define gradle-jansi-native-library
  (package
    (inherit java-jansi-native)
    (name "gradle-jansi-native-library")
    (source #f)
    (build-system gnu-build-system)
    (arguments
     (let ((sources (with-parameters ((%current-system "x86_64-linux"))
                      gradle-jansi-native-sources)))
       (list #:tests? #f
             #:phases
             #~(modify-phases %standard-phases
                 (delete 'unpack)
                 (delete 'configure)
                 (replace 'build
                   (lambda _
                     (let ((source (string-append #$sources "/src"))
                           (jni-headers #$gradle-x86-jni-headers))
                       (apply invoke "gcc" "-shared" "-fPIC" "-O2" "-fstack-protector"
                              "-Wl,-soname,libjansi.so" "-o" "libjansi.so"
                              "-I" jni-headers
                              "-I" (string-append jni-headers "/linux")
                              ;; Linux/glibc features checked by upstream custom.m4.
                              "-DHAVE_UNISTD_H" "-DHAVE_STDLIB_H" "-DHAVE_STRINGS_H"
                              "-DHAVE_ISATTY" "-DHAVE_TTYNAME" "-DHAVE_TCGETATTR"
                              "-DHAVE_TCSETATTR" "-DHAVE_IOCTL" "-DHAVE_IOCTL_H"
                              "-DHAVE_OPENPTY" "-DHAVE_PTY_H" "-DHAVE_TERMIOS_H"
                              (find-files source "^(jansi.*|hawtjni)\\.c$")))))
                 (replace 'install
                   (lambda _
                     (install-file "libjansi.so" (string-append #$output "/lib"))))))))
    (propagated-inputs '())))

(define java-jansi-1.14
  (package
    (inherit (@@ (gradle) java-jansi-1))
    (version "1.14")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/fusesource/jansi")
             (commit (string-append "jansi-project-" version))))
       (file-name (git-file-name "jansi" version))
       (sha256
        (base32 %jansi-1.14-sha256))))
    (arguments
     (substitute-keyword-arguments
         (package-arguments (@@ (gradle) java-jansi-1))
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (add-after 'build 'embed-jansi-native
             (lambda* (#:key inputs #:allow-other-keys)
               (let ((hawtjni-jar
                      (search-input-file
                       inputs
                       ,(string-append "/lib/m2/org/fusesource/hawtjni/hawtjni-runtime/"
                                       (package-version java-hawtjni) "/hawtjni-runtime-"
                                       (package-version java-hawtjni) ".jar")))
                     (resources "build/classes/META-INF/native"))
                 (copy-recursively
                  ,(file-append gradle-jansi-native-sources "/classes")
                  "build/classes/org/fusesource/jansi/internal")
                 (install-file
                  ,(file-append gradle-jansi-native-library "/lib/libjansi.so")
                  (string-append resources "/linux64"))
                 (install-file
                  ,(with-parameters ((%current-system "i686-linux"))
                     (file-append gradle-jansi-native-library "/lib/libjansi.so"))
                  (string-append resources "/linux32"))
                 (with-directory-excursion "build/classes"
                   (invoke "jar" "xf" hawtjni-jar "org/fusesource/hawtjni/runtime"))
                 (invoke "jar" "-cf" "build/jar/jansi.jar"
                         "-C" "build/classes" "."))))))))
    (propagated-inputs
     (list java-jansi-native java-hawtjni))))

(define java-bouncycastle-1.57
  (package
    (inherit java-bouncycastle)
    (version "1.57")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/bcgit/bc-java")
             (commit "r1rv57")))
       (file-name (git-file-name (package-name java-bouncycastle) version))
       (sha256
        (base32 %bouncycastle-1.57-sha256))
       (modules '((guix build utils)))
       (snippet
        '(begin
           (for-each delete-file
                     (find-files "." "\\.jar$"))
           #t))))))

(define java-gson-2.7
  (package
    (inherit java-gson)
    (version "2.7")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/google/gson/archive/"
                           "gson-parent-" version ".tar.gz"))
       (sha256
        (base32 %gson-2.7-sha256))))))

(define java-jzlib-1.1.3
  (package
    (inherit
     (maven-source-jar-package
      "java-jzlib" "com.jcraft" "jzlib" "1.1.3"
      "1ksq2rnfyjwhmiwp16lh1zx8g5ia4nj602yqwzk28w6f85wxdsrm"
      '()))
    (home-page "https://www.jcraft.com/jzlib/")
    (license license:bsd-3)))

(define java-jsch-0.1.54
  (package
    (inherit java-jsch)
    (version "0.1.54")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "mirror://sourceforge/jsch/jsch/"
                           version "/jsch-" version ".zip"))
       (sha256
        (base32 %jsch-0.1.54-sha256))))
    (inputs (list java-jzlib-1.1.3))
    (arguments
     (substitute-keyword-arguments (package-arguments java-jsch)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (add-before 'build 'provide-jzlib
             (lambda* (#:key inputs #:allow-other-keys)
               ;; The upstream Ant build enables Compression.java when its
               ;; library path contains JZlib.
               (install-file (search-input-file inputs "/share/java/jzlib.jar")
                             "lib")))))))))

(define java-log4j-1.2.12
  (package
    (name "java-log4j")
    (version "1.2.12")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://archive.apache.org/dist/logging/log4j/"
                           version "/logging-log4j-" version ".tar.gz"))
       (sha256
        (base32 %log4j-1.2.12-sha256))
       (modules '((guix build utils)))
       (snippet
        '(begin
           (delete-file-recursively "dist")
           (for-each delete-file
                     (find-files "." "\\.(class|jar)$"))
           #t))))
    (build-system ant-build-system)
    (arguments
     `(#:build-target "jar"
       #:tests? #f                    ; no standalone test target
       #:phases
       (modify-phases %standard-phases
         (add-before 'install 'generate-pom
           (generate-pom.xml "pom.xml" "log4j" "log4j" ,version))
         (replace 'install (install-from-pom "pom.xml")))))
    (home-page "https://logging.apache.org/log4j/1.2/")
    (synopsis "Logging framework for Java")
    (description "Log4j 1.2 is a Java logging framework.")
    (license license:asl2.0)))

(define java-commons-logging-api-1.1
  (package
    (inherit java-commons-logging-minimal)
    (name "java-commons-logging-api")
    (version "1.1")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://archive.apache.org/dist/commons/logging/source/"
             "commons-logging-" version "-src.tar.gz"))
       (sha256
        (base32 %commons-logging-1.1-sha256))
       (modules '((guix build utils)))
       (snippet
        '(begin
           (for-each delete-file
                     (find-files "." "\\.(class|jar)$"))
           #t))))
    (arguments
     `(#:build-target "compile"
       #:tests? #f                    ; tests require old external loggers
       #:phases
       (modify-phases %standard-phases
         (add-before 'install 'keep-api-jar-only
           (lambda _
             (for-each delete-file
                       (find-files
                        "target"
                        "^commons-logging(-adapters)?-1\\.1\\.jar$"))))
         (add-before 'install 'generate-pom
           (generate-pom.xml "pom.xml" "commons-logging"
                             "commons-logging-api" ,version))
         (replace 'install (install-from-pom "pom.xml")))))
    (inputs
     (list java-classpathx-servletapi))))

(define java-geronimo-xbean-reflect-3.4
  (package
    (inherit java-geronimo-xbean-reflect)
    (version "3.4")
    (source
     (origin
       (method svn-fetch)
       (uri (svn-reference
             (url "https://svn.apache.org/repos/asf/geronimo/xbean/tags/xbean-3.4/")
             (revision 1807396)))
       (file-name (string-append (package-name java-geronimo-xbean-reflect)
                                 "-" version))
       (sha256
        (base32 %xbean-3.4-sha256))))
    (arguments
     (substitute-keyword-arguments
         (package-arguments java-geronimo-xbean-reflect)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (add-after 'unpack 'patch-asm3-api
             (lambda _
               (substitute*
                   "xbean-reflect/src/main/java/org/apache/xbean/recipe/AsmParameterNameLoader.java"
                 (("reader\\.accept\\(visitor, false\\)")
                  "reader.accept(visitor, 0)"))))
           (delete 'fix-source)))))
    (inputs
     `(("asm" ,java-asm-3)
       ("log4j" ,java-log4j-1.2.12)
       ("logging" ,java-commons-logging-api-1.1)))))

(define java-plexus-utils-2.0.6
  (maven-source-jar-package
   "java-plexus-utils" "org.codehaus.plexus" "plexus-utils" "2.0.6"
   %plexus-utils-2.0.6-sources-sha256
   '()))

(define java-plexus-interpolation-1.14
  (maven-source-jar-package
   "java-plexus-interpolation" "org.codehaus.plexus"
   "plexus-interpolation" "1.14"
   %plexus-interpolation-1.14-sources-sha256
   '()))

(define java-plexus-component-annotations-1.5.5
  (maven-source-jar-package
   "java-plexus-component-annotations" "org.codehaus.plexus"
   "plexus-component-annotations" "1.5.5"
   %plexus-component-annotations-1.5.5-sources-sha256
   '()))

(define java-plexus-classworlds-2.4
  (maven-source-jar-package
   "java-plexus-classworlds" "org.codehaus.plexus"
   "plexus-classworlds" "2.4"
   %plexus-classworlds-2.4-sources-sha256
   '()))

(define java-plexus-container-default-1.5.5
  (maven-source-jar-package
   "java-plexus-container-default" "org.codehaus.plexus"
   "plexus-container-default" "1.5.5"
   %plexus-container-default-1.5.5-sources-sha256
   (list java-plexus-classworlds-2.4
         java-plexus-component-annotations-1.5.5
         java-plexus-utils-2.0.6
         java-geronimo-xbean-reflect-3.4
         java-guava
         java-junit)))

(define java-plexus-sec-dispatcher-1.3
  (maven-source-jar-package
   "java-plexus-sec-dispatcher" "org.sonatype.plexus"
   "plexus-sec-dispatcher" "1.3"
   %plexus-sec-dispatcher-1.3-sources-sha256
   (list java-javax-inject
         java-plexus-cipher-1.7
         java-plexus-component-annotations-1.5.5
         java-plexus-container-default-1.5.5
         java-plexus-utils-2.0.6)))

(define maven-wagon-provider-api-2.4
  (maven-source-jar-package
   "maven-wagon-provider-api" "org.apache.maven.wagon"
   "wagon-provider-api" "2.4"
   %wagon-provider-api-2.4-sources-sha256
   (list java-plexus-utils-2.0.6)))

(define maven-wagon-file-2.4
  (maven-source-jar-package
   "maven-wagon-file" "org.apache.maven.wagon" "wagon-file" "2.4"
   %wagon-file-2.4-sources-sha256
   (list java-plexus-component-annotations-1.5.5
         java-plexus-utils-2.0.6
         maven-wagon-provider-api-2.4)
   #:plexus-metadata? #t))

(define maven-wagon-http-shared4-2.4
  (maven-source-jar-package
   "maven-wagon-http-shared4" "org.apache.maven.wagon"
   "wagon-http-shared4" "2.4"
   %wagon-http-shared4-2.4-sources-sha256
   (list java-commons-io
         java-httpcomponents-httpclient
         java-httpcomponents-httpcore
         java-jsoup-package
         java-plexus-component-annotations-1.5.5
         java-plexus-utils-2.0.6
         maven-wagon-provider-api-2.4)))

(define maven-wagon-http-2.4
  (maven-source-jar-package
   "maven-wagon-http" "org.apache.maven.wagon" "wagon-http" "2.4"
   %wagon-http-2.4-sources-sha256
   (list java-httpcomponents-httpclient
         java-httpcomponents-httpcore
         java-plexus-component-annotations-1.5.5
         java-plexus-utils-2.0.6
         maven-wagon-http-shared4-2.4
         maven-wagon-provider-api-2.4)))

(define java-sonatype-aether-connector-wagon-1.13.1
  (maven-source-jar-package
   "java-sonatype-aether-connector-wagon" "org.sonatype.aether"
   "aether-connector-wagon" "1.13.1"
   %aether-connector-wagon-1.13.1-sources-sha256
   (list java-plexus-component-annotations-1.5.5
         java-plexus-classworlds-2.4
         java-plexus-container-default-1.5.5
         java-plexus-utils-2.0.6
         java-sonatype-aether-api-1.13
         java-sonatype-aether-spi-1.13
         java-sonatype-aether-util-1.13
         maven-wagon-provider-api-2.4)
   #:plexus-metadata? #t))

(define java-jatl-0.2.2
  (maven-source-jar-package
   "java-jatl" "com.googlecode.jatl" "jatl" "0.2.2"
   %jatl-0.2.2-sources-sha256
   (list java-commons-lang)))

(define java-httpcomponents-httpcore-4.4.4
  (maven-source-jar-package
   "java-httpcomponents-httpcore" "org.apache.httpcomponents"
   "httpcore" "4.4.4"
   %httpcore-4.4.4-sources-sha256
   '()))

(define java-jcifs-1.3.17
  (maven-source-jar-package
   "java-jcifs" "jcifs" "jcifs" "1.3.17"
   %jcifs-1.3.17-sources-sha256
   (list java-javaee-servletapi)))

(define java-xml-apis-1.3.04
  (package
    (inherit
     (maven-source-jar-package
      "java-xml-apis" "xml-apis" "xml-apis" "1.3.04"
      "1jiphdnzj1mc5z6m2f0k8bm8h8887hdrk1bs9d645m97ayd2246k"
      '()))
    (home-page "https://xerces.apache.org/xml-commons/")
    (license (package-license java-jaxp))))

(define java-xerces-2.9.1
  (package
    (inherit java-xerces)
    (version "2.9.1")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "mirror://apache/xerces/j/source/"
                           "Xerces-J-src." version ".tar.gz"))
       (sha256
        (base32 %xerces-2.9.1-sha256))))
    (arguments
     (substitute-keyword-arguments (package-arguments java-xerces)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (add-after 'unpack 'patch-build-for-guix-inputs
             (lambda _
               (substitute* "build.xml"
                 (("\r") "")
                 (("classname=\"org.apache.xerces.util.XJavac\"")
                  "classname=\"org.apache.tools.ant.taskdefs.Javac\"")
                 (("debug=\"\\$\\{debug\\}\"")
                  "debug=\"${debug}\" nowarn=\"true\"")
                 (("\\$\\{build.dir\\}/classes:\\$\\{tools.dir\\}/\\$\\{jar.apis\\}:\\$\\{tools.dir\\}/\\$\\{jar.resolver\\}:\\$\\{tools.dir\\}/\\$\\{jar.serializer\\}")
                  "${build.dir}/classes:${jar.jaxp}:${jar.apis-ext}:${jar.resolver}")
                 (("includeJavaRuntime=\"false\"")
                  (string-append
                   "includeJavaRuntime=\"true\"\n"
                   "           bootclasspath=\"${jar.jaxp}:"
                   "${jar.apis-ext}:${jar.resolver}\"")))))
           (add-after 'patch-build-for-guix-inputs
               'provide-empty-xml-commons-sources
             (lambda _
               (mkdir-p "tools/empty")
               (invoke "jar" "cf" "tools/xml-commons-external-src.zip"
                       "-C" "tools/empty" ".")))))))))

(define java-nekohtml-1.9.14
  (maven-source-jar-package
   "java-nekohtml" "net.sourceforge.nekohtml" "nekohtml" "1.9.14"
   %nekohtml-1.9.14-sources-sha256
   (list java-xerces-2.9.1)
   #:encoding "ISO-8859-1"
   #:exclude-java-files
   '("./org/cyberneko/html/xercesbridge/XercesBridge_2_0.java"
     "./org/cyberneko/html/xercesbridge/XercesBridge_2_1.java")))

(define java-fasterxml-jackson-annotations-2.6.6
  (package
    (inherit java-fasterxml-jackson-annotations)
    (version "2.6.6")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/FasterXML/"
                           "jackson-annotations/archive/"
                           "jackson-annotations-" version ".tar.gz"))
       (sha256
        (base32 %jackson-annotations-2.6.6-sha256))))
    (arguments
     (substitute-keyword-arguments
         (package-arguments java-fasterxml-jackson-annotations)
       ((#:tests? _ #f) #f)))))

(define java-fasterxml-jackson-core-2.6.6
  (package
    (inherit java-fasterxml-jackson-core)
    (version "2.6.6")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/FasterXML/"
                           "jackson-core/archive/"
                           "jackson-core-" version ".tar.gz"))
       (sha256
        (base32 %jackson-core-2.6.6-sha256))))))

(define java-fasterxml-jackson-databind-2.6.6
  (package
    (inherit java-fasterxml-jackson-databind)
    (version "2.6.6")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/FasterXML/"
                           "jackson-databind/archive/"
                           "jackson-databind-" version ".tar.gz"))
       (sha256
        (base32 %jackson-databind-2.6.6-sha256))))
    (inputs
     (list java-fasterxml-jackson-annotations-2.6.6
           java-fasterxml-jackson-core-2.6.6))))

(define java-fasterxml-jackson-dataformat-cbor-2.6.6
  (maven-source-jar-package
   "java-fasterxml-jackson-dataformat-cbor"
   "com.fasterxml.jackson.dataformat" "jackson-dataformat-cbor" "2.6.6"
   %jackson-dataformat-cbor-2.6.6-sources-sha256
   (list java-fasterxml-jackson-core-2.6.6)))

(define java-joda-time-2.8.2
  (package
    (inherit java-joda-time)
    (version "2.8.2")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/JodaOrg/joda-time/archive/v"
                           version ".tar.gz"))
       (file-name (string-append "java-joda-time-" version ".tar.gz"))
       (sha256
        (base32 %joda-time-2.8.2-sha256))))))

(define maven-3.0.4-pom
  (package
    (inherit maven-3.0-pom-package)
    (version "3.0.4")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/apache/maven")
             (commit (string-append "maven-" version))))
       (file-name (git-file-name "maven" version))
       (sha256
        (base32 %maven-3.0.4-sha256))
       (modules '((guix build utils)))
       (snippet
        '(begin
           (for-each delete-file (find-files "." "\\.jar$"))
           (for-each (lambda (file) (chmod file #o644))
                     (find-files "." "."))
           #t))
       (patches
        (search-patches "maven-generate-component-xml.patch"
                        "maven-generate-javax-inject-named.patch"))))))

(define java-sonatype-aether-impl-1.13
  (package
    (inherit java-sonatype-aether-impl)
    (version (package-version java-sonatype-aether-api-1.13))
    (source (package-source java-sonatype-aether-api-1.13))
    (arguments
     (substitute-keyword-arguments
         (package-arguments java-sonatype-aether-impl)
       ((#:phases phases)
        `(modify-phases ,phases
           (add-after 'unpack 'patch-plexus-test-role-hints
             (lambda _
               (substitute*
                   "aether-impl/src/test/java/org/sonatype/aether/impl/PlexusSupportTest.java"
                 (("import java.util.List;")
                  (string-append "import java.util.List;\n\n"
                                 "import org.codehaus.plexus.component.repository.ComponentDescriptor;"))
                 (("getContainer\\(\\)\\.addComponent\\( new StubVersionRangeResolver\\(\\), VersionRangeResolver\\.class, null \\);")
                  "addComponent( VersionRangeResolver.class, StubVersionRangeResolver.class );")
                 (("getContainer\\(\\)\\.addComponent\\( new StubVersionResolver\\(\\), VersionResolver\\.class, null \\);")
                  "addComponent( VersionResolver.class, StubVersionResolver.class );")
                 (("getContainer\\(\\)\\.addComponent\\( new StubArtifactDescriptorReader\\(\\), ArtifactDescriptorReader\\.class, null \\);")
                  "addComponent( ArtifactDescriptorReader.class, StubArtifactDescriptorReader.class );")
                 (("^}\n")
                  (string-append
                   "    private <T> void addComponent( Class<T> role, Class<? extends T> implementation )\n"
                   "        throws Exception\n"
                   "    {\n"
                   "        ComponentDescriptor<T> descriptor = new ComponentDescriptor<T>();\n"
                   "        descriptor.setRole( role.getName() );\n"
                   "        descriptor.setRoleClass( role );\n"
                   "        descriptor.setRoleHint( \"default\" );\n"
                   "        descriptor.setImplementation( implementation.getName() );\n"
                   "        descriptor.setImplementationClass( implementation );\n"
                   "        getContainer().addComponentDescriptor( descriptor );\n"
                   "    }\n"
                   "\n"
                   "}\n")))))
           (add-after 'generate-metadata 'patch-plexus-component-metadata
             (lambda _
               (let ((file "build/classes/META-INF/plexus/components.xml"))
                 (for-each
                  (lambda (role)
                    (substitute* file
                      (((string-append "<role>" role "</role>\r?\n"
                                       "          <field-name>"))
                       (string-append "<role>" role "</role>\n"
                                      "          <role-hint>default</role-hint>\n"
                                      "          <field-name>"))))
                  (list "org.codehaus.plexus.logging.Logger"
                        "org.sonatype.aether.impl.ArtifactDescriptorReader"
                        "org.sonatype.aether.impl.ArtifactResolver"
                        "org.sonatype.aether.impl.DependencyCollector"
                        "org.sonatype.aether.impl.Deployer"
                        "org.sonatype.aether.impl.Installer"
                        "org.sonatype.aether.impl.LocalRepositoryProvider"
                        "org.sonatype.aether.impl.MetadataResolver"
                        "org.sonatype.aether.impl.RemoteRepositoryManager"
                        "org.sonatype.aether.impl.RepositoryEventDispatcher"
                        "org.sonatype.aether.impl.SyncContextFactory"
                        "org.sonatype.aether.impl.UpdateCheckManager"
                        "org.sonatype.aether.impl.VersionRangeResolver"
                        "org.sonatype.aether.impl.VersionResolver"
                        "org.sonatype.aether.spi.io.FileProcessor"
                        "org.sonatype.aether.spi.log.Logger")))))))))
    (propagated-inputs
     (list java-sonatype-aether-api-1.13
           java-sonatype-aether-spi-1.13
           java-sonatype-aether-util-1.13
           java-plexus-component-annotations
           java-plexus-container-default
           java-slf4j-api))
    (native-inputs
     (list java-junit java-plexus-component-metadata
           java-sonatype-aether-test-util-1.13))))

(define (maven-3.0.4-package-input input)
  (cond
   ((package? input)
    (cond
     ((eq? input maven-3.0-pom-package) maven-3.0.4-pom)
     ((eq? input maven-3.0-artifact) maven-3.0.4-artifact)
     ((eq? input maven-3.0-model) maven-3.0.4-model)
     ((eq? input maven-3.0-settings) maven-3.0.4-settings)
     ((eq? input maven-3.0-settings-builder) maven-3.0.4-settings-builder)
     ((eq? input maven-3.0-model-builder) maven-3.0.4-model-builder)
     ((eq? input maven-3.0-plugin-api) maven-3.0.4-plugin-api)
     ((eq? input maven-3.0-repository-metadata)
      maven-3.0.4-repository-metadata)
     ((eq? input maven-3.0-aether-provider) maven-3.0.4-aether-provider)
     ((eq? input maven-3.0-core) maven-3.0.4-core)
     ((eq? input maven-3.0-compat) maven-3.0.4-compat)
     ((eq? input java-sonatype-aether-api) java-sonatype-aether-api-1.13)
     ((eq? input java-sonatype-aether-spi) java-sonatype-aether-spi-1.13)
     ((eq? input java-sonatype-aether-util) java-sonatype-aether-util-1.13)
     ((eq? input java-sonatype-aether-impl) java-sonatype-aether-impl-1.13)
     (else input)))
   ((and (pair? input) (pair? (cdr input)) (package? (cadr input)))
    `(,(car input)
      ,(maven-3.0.4-package-input (cadr input))
      ,@(cddr input)))
   (else input)))

(define (maven-3.0.4-module base-package)
  (package
    (inherit base-package)
    (version (package-version maven-3.0.4-pom))
    (source (package-source maven-3.0.4-pom))
    (inputs
     (map maven-3.0.4-package-input
          (package-inputs base-package)))
    (propagated-inputs
     (map maven-3.0.4-package-input
          (package-propagated-inputs base-package)))
    (native-inputs
     (map maven-3.0.4-package-input
          (package-native-inputs base-package)))))

(define maven-3.0.4-artifact
  (maven-3.0.4-module maven-3.0-artifact))
(define maven-3.0.4-model
  (maven-3.0.4-module maven-3.0-model))
(define maven-3.0.4-settings
  (maven-3.0.4-module maven-3.0-settings))
(define maven-3.0.4-settings-builder
  (maven-3.0.4-module maven-3.0-settings-builder))
(define maven-3.0.4-model-builder
  (let ((base (maven-3.0.4-module maven-3.0-model-builder)))
    (package
      (inherit base)
      (native-inputs
       (modify-inputs (package-native-inputs base)
         (prepend java-xmlunit-legacy))))))
(define maven-3.0.4-plugin-api
  (maven-3.0.4-module maven-3.0-plugin-api))
(define maven-3.0.4-repository-metadata
  (maven-3.0.4-module maven-3.0-repository-metadata))
(define maven-3.0.4-aether-provider
  (maven-3.0.4-module maven-3.0-aether-provider))
(define maven-3.0.4-core
  (maven-3.0.4-module maven-3.0-core))
(define maven-3.0.4-compat
  (maven-3.0.4-module maven-3.0-compat))

(define ant-1.9.6
  (package
    (inherit ant)
    (version "1.9.6")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://archive.apache.org/dist/ant/source/apache-ant-"
                           version "-src.tar.gz"))
       (sha256
        (base32 %ant-1.9.6-sha256))))))

(define apache-parent-pom-9
  (make-apache-parent-pom
   "9" "13g5s4m1vxhc04gaap88jffphg4rhpfaj44vigg6d2w9arfxbl1w"))

(define apache-commons-parent-pom-24
  (make-apache-commons-parent-pom
   "24" "1q2476xq462j31yv4a0dkk61bbdza4sn95zhsjzpcfy2ypmbcq9i"
   apache-parent-pom-9))

(define apache-commons-parent-pom-22
  (make-apache-commons-parent-pom
   "22" "1bhzaa5p9r0hgc52y3j7pa806s1yp7nqhh8yngqc2y658jy948qf"
   apache-parent-pom-9))

(define apache-commons-parent-pom-42
  (make-apache-commons-parent-pom
   "42" "1x7hpi2zwibfd73ixwabg86qywn9s999a6rbsay28lwg2yp9ldng"
   apache-parent-pom-18))

(define java-commons-codec-1.6
  (package
    (inherit java-commons-codec)
    (version "1.6")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://archive.apache.org/dist/commons/codec/source/"
             "commons-codec-" version "-src.tar.gz"))
       (sha256
        (base32 %commons-codec-1.6-sha256))))
    (propagated-inputs
     (list apache-commons-parent-pom-22))))

(define java-commons-compress-1.14
  (package
    (inherit java-commons-compress)
    (version "1.14")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://archive.apache.org/dist/commons/compress/source/"
             "commons-compress-" version "-src.tar.gz"))
       (sha256
        (base32 %commons-compress-1.14-sha256))))
    (propagated-inputs
     (list java-brotli
           java-osgi-core
           java-xz
           apache-commons-parent-pom-42))))

(define node-requirejs-optimizer-2.1.9
  (package
    (name "node-requirejs-optimizer")
    (version %requirejs-optimizer-2.1.9-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/requirejs/r.js/archive/"
                           "refs/tags/" version ".tar.gz"))
       (file-name (string-append name "-" version ".tar.gz"))
       (sha256
        (base32 %requirejs-optimizer-2.1.9-sha256))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file "dist/r.js")
                   #t))))
    (build-system trivial-build-system)
    (arguments
     `(#:modules ((guix build utils))
       #:builder
       (begin
         (use-modules (guix build utils))
         (let* ((source (assoc-ref %build-inputs "source"))
                (node (search-input-file %build-inputs "/bin/node"))
                (tar (search-input-file %build-inputs "/bin/tar"))
                (zstd (search-input-file %build-inputs "/bin/zstd"))
                (out (assoc-ref %outputs "out")))
           (invoke tar "--use-compress-program" zstd "-xf" source)
           (chdir (string-append "r.js-" ,version))
           (invoke node "dist.js")
           (install-file "r.js"
                         (string-append out "/share/node/requirejs"))))))
    (native-inputs
     (list node tar-package zstd))
    (home-page "https://requirejs.org/")
    (synopsis "RequireJS optimizer built from source")
    (description
     "This package builds the RequireJS optimizer from its source modules.  It
is used by the jQuery 1.11.0 bootstrap resource build.")
    (license license:expat)))

(define js-sizzle-1.10.16
  (package
    (name "js-sizzle")
    (version %sizzle-1.10.16-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/jquery/sizzle/archive/"
                           "refs/tags/" version ".tar.gz"))
       (file-name (string-append name "-" version ".tar.gz"))
       (sha256
        (base32 %sizzle-1.10.16-sha256))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file (find-files "dist" ".*"))
                   #t))))
    (build-system trivial-build-system)
    (arguments
     `(#:modules ((guix build utils))
       #:builder
       (begin
         (use-modules (guix build utils))
         (let* ((source (assoc-ref %build-inputs "source"))
                (node (search-input-file %build-inputs "/bin/node"))
                (tar (search-input-file %build-inputs "/bin/tar"))
                (zstd (search-input-file %build-inputs "/bin/zstd"))
                (out (assoc-ref %outputs "out")))
           (invoke tar "--use-compress-program" zstd "-xf" source)
           (chdir (string-append "sizzle-" ,version))
           (call-with-output-file "build-sizzle.js"
             (lambda (port)
               (display
                "const RealDate = Date;
class FixedDate extends RealDate {
  constructor(...args) {
    return args.length ? new RealDate(...args)
      : new RealDate('2014-01-13T00:00:00Z');
  }
  static now() {
    return new RealDate('2014-01-13T00:00:00Z').getTime();
  }
}
global.Date = FixedDate;
const fs = require('fs');
const path = require('path');
const pkg = JSON.parse(fs.readFileSync('package.json', 'utf8'));
const grunt = {
  config: key => key === 'pkg.version' ? pkg.version : undefined,
  file: {
    read: file => fs.readFileSync(file, 'utf8'),
    write: (file, text) => {
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, text);
    }
  },
  log: { ok: () => {} },
  registerMultiTask: (name, desc, fn) => fn.call({
    data: { dest: 'dist/sizzle.js', src: 'src/sizzle.js' }
  })
};
require('./tasks/compile.js')(grunt);
"
                port)))
           (mkdir-p "dist")
           (setenv "TZ" "UTC")
           (invoke node "build-sizzle.js")
           (install-file "dist/sizzle.js"
                         (string-append out "/share/javascript/sizzle"))))))
    (native-inputs
     (list node tar-package zstd))
    (home-page "https://sizzlejs.com/")
    (synopsis "CSS selector engine built from source")
    (description
     "This package builds Sizzle 1.10.16 from its source file using the
upstream compile task.")
    (license license:expat)))

(define js-jquery-min-1.11.0
  (package
    (name "js-jquery-min")
    (version %jquery-1.11.0-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/jquery/jquery/archive/"
                           "refs/tags/" version ".tar.gz"))
       (file-name (string-append name "-" version ".tar.gz"))
       (sha256
        (base32 %jquery-1.11.0-sha256))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file (find-files "dist" ".*"))
                   (for-each delete-file
                             (find-files "src/sizzle/dist" ".*"))
                   #t))))
    (build-system trivial-build-system)
    (arguments
     `(#:modules ((guix build utils))
       #:builder
       (begin
         (use-modules (guix build utils))
         (let* ((source (assoc-ref %build-inputs "source"))
                (node (search-input-file %build-inputs "/bin/node"))
                (tar (search-input-file %build-inputs "/bin/tar"))
                (zstd (search-input-file %build-inputs "/bin/zstd"))
                (rjs (string-append
                      (assoc-ref %build-inputs "node-requirejs-optimizer")
                      "/share/node/requirejs/r.js"))
                (sizzle (string-append
                         (assoc-ref %build-inputs "js-sizzle")
                         "/share/javascript/sizzle/sizzle.js"))
                (out (assoc-ref %outputs "out"))
                (share (string-append out "/share/javascript/jquery"))
                (m2 (string-append out "/lib/m2/jquery/jquery.min/"
                                   ,version))
                (artifact (string-append m2 "/jquery.min-" ,version))
                (banner (string-append
                         "/*! jQuery v" ,version
                         " | (c) 2005, 2014 jQuery Foundation, Inc. | "
                         "jquery.org/license */")))
           (invoke tar "--use-compress-program" zstd "-xf" source)
           (chdir (string-append "jquery-" ,version))
           (mkdir-p "dist")
           (mkdir-p "src/sizzle/dist")
           (mkdir-p "node_modules/requirejs")
           (copy-file rjs "node_modules/requirejs/index.js")
           (copy-file sizzle "src/sizzle/dist/sizzle.js")
           (call-with-output-file "build-jquery.js"
             (lambda (port)
               (display
                "const RealDate = Date;
class FixedDate extends RealDate {
  constructor(...args) {
    return args.length ? new RealDate(...args)
      : new RealDate('2014-01-23T21:02:00Z');
  }
  static now() {
    return new RealDate('2014-01-23T21:02:00Z').getTime();
  }
}
global.Date = FixedDate;
const fs = require('fs');
const path = require('path');
const config = { pkg: JSON.parse(fs.readFileSync('package.json', 'utf8')) };
function getConfig(key) {
  const parts = Array.isArray(key) ? key : String(key).split('.');
  let value = config;
  for (const part of parts) {
    value = value && value[part];
  }
  return value;
}
function setConfig(key, value) {
  const parts = String(key).split('.');
  let obj = config;
  for (let i = 0; i < parts.length - 1; i++) {
    obj = obj[parts[i]] = obj[parts[i]] || {};
  }
  obj[parts[parts.length - 1]] = value;
}
const pending = new Promise((resolve, reject) => {
  const grunt = {
    option: () => undefined,
    config: Object.assign(getConfig, { set: setConfig }),
    verbose: { writeln: () => {}, writeflags: () => {} },
    log: { writeln: () => {}, ok: () => {}, error: console.error },
    file: {
      readJSON: file => JSON.parse(fs.readFileSync(file, 'utf8')),
      write: (file, text) => {
        fs.mkdirSync(path.dirname(file), { recursive: true });
        fs.writeFileSync(file, text);
      }
    },
    registerTask: () => {},
    registerMultiTask: (name, desc, fn) => {
      fn.call({
        flags: { '*': true },
        data: {
          dest: 'dist/jquery.js',
          minimum: [ 'core', 'selector' ],
          removeWith: {
            ajax: [ 'manipulation/_evalUrl' ],
            callbacks: [ 'deferred' ],
            css: [ 'effects', 'dimensions', 'offset' ]
          }
        },
        async: () => err => err ? reject(err) : resolve()
      });
    }
  };
  require('./build/tasks/build.js')(grunt);
});
pending.catch(err => {
  console.error(err);
  process.exit(1);
});
"
                port)))
           (setenv "TZ" "UTC")
           (invoke node "build-jquery.js")
           (call-with-output-file "minify-jquery.js"
             (lambda (port)
               (display
                "const fs = require('fs');
const r = require('./node_modules/requirejs/index.js');
r.optimize({
  baseUrl: 'dist',
  name: 'jquery',
  out: 'dist/jquery.min.body.js',
  optimize: 'uglify2',
  preserveLicenseComments: false,
  generateSourceMaps: false,
  uglify2: {
    output: { ascii_only: true },
    compress: { hoist_funs: false, loops: false, unused: false }
  }
}, function () {
  const banner = fs.readFileSync('banner.txt', 'utf8');
  const body = fs.readFileSync('dist/jquery.min.body.js', 'utf8');
  fs.writeFileSync('dist/jquery.min.js', banner + '\\n' + body);
}, function (err) {
  console.error(err);
  process.exit(1);
});
"
                port)))
           (call-with-output-file "banner.txt"
             (lambda (port)
               (display banner port)))
           (invoke node "minify-jquery.js")
           (mkdir-p share)
           (mkdir-p m2)
           (copy-file "dist/jquery.min.js"
                      (string-append share "/jquery.min.js"))
           (copy-file "dist/jquery.min.js"
                      (string-append artifact ".js"))
           (call-with-output-file (string-append artifact ".pom")
             (lambda (port)
               (format port
                       "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>jquery</groupId>~%~
  <artifactId>jquery.min</artifactId>~%~
  <version>~a</version>~%~
  <packaging>js</packaging>~%~
</project>~%"
                       ,version)))))))
    (native-inputs
     (list node tar-package zstd
           node-requirejs-optimizer-2.1.9 js-sizzle-1.10.16))
    (home-page "https://jquery.com/")
    (synopsis "jQuery minified browser library built from source")
    (description
     "This package builds jQuery 1.11.0 from the upstream source modules and
installs the @code{jquery:jquery.min:1.11.0@js} Maven artifact expected by the
Gradle 4.2.1 reporting build.")
    (license license:expat)))

(define java-asm-tree-6
  (package
    (inherit java-asm)
    (name "java-asm-tree")
    (arguments
     (substitute-keyword-arguments (package-arguments java-asm)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (replace 'build-jars
             (lambda _
               (mkdir "dist")
               (invoke "jar"
                       "-cf" (string-append "dist/asm-tree-"
                                            ,(package-version java-asm)
                                            ".jar")
                       "-C" "output/build/tmp"
                       "org/objectweb/asm/tree")))
           (replace 'install
             (install-from-pom "archive/asm-tree.pom"))))))
    (inputs
     (list java-asm))))

(define java-asm-commons-6
  (package
    (inherit java-asm)
    (name "java-asm-commons")
    (arguments
     (substitute-keyword-arguments (package-arguments java-asm)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (replace 'build-jars
             (lambda _
               (mkdir "dist")
               (invoke "jar"
                       "-cf" (string-append "dist/asm-commons-"
                                            ,(package-version java-asm)
                                            ".jar")
                       "-C" "output/build/tmp"
                       "org/objectweb/asm/commons")))
           (replace 'install
             (install-from-pom "archive/asm-commons.pom"))))))
    (inputs
     (list java-asm java-asm-tree-6))))

(define java-asm-all-5
  (package
    (name "java-asm-all")
    (version "5.0.3")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://repo1.maven.org/maven2/org/ow2/asm/"
                           "asm-all/" version "/asm-all-" version
                           "-sources.jar"))
       (sha256
        (base32 "1wbbr167f6n679n1bf0m2bns9nvaqwvgvz4i6brxpcq9v44y77hy"))))
    (build-system ant-build-system)
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda _
             (mkdir-p "build/classes")
             (apply invoke "javac"
                    "-source" "1.6"
                    "-target" "1.6"
                    "-d" "build/classes"
                    (find-files "." "\\.java$"))
             (invoke "jar" "-cf"
                     (string-append "asm-all-" ,version ".jar")
                     "-C" "build/classes" ".")))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (share (string-append out "/share/java"))
                    (m2 (string-append out "/lib/m2/org/ow2/asm/"
                                       "asm-all/" ,version))
                    (jar (string-append "asm-all-" ,version ".jar"))
                    (pom (string-append m2 "/asm-all-" ,version ".pom")))
               (mkdir-p share)
               (mkdir-p m2)
               (copy-file jar (string-append share "/" jar))
               (copy-file jar (string-append m2 "/" jar))
               (call-with-output-file pom
                 (lambda (port)
                   (format port
                           "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>org.ow2.asm</groupId>~%~
  <artifactId>asm-all</artifactId>~%~
  <version>~a</version>~%~
</project>~%"
                           ,version)))))))))
    (home-page "https://asm.ow2.io/")
    (synopsis "ASM all-in-one bytecode manipulation framework jar")
    (description
     "This package builds the ASM 5 all-in-one jar from source for Gradle
bootstrap stages that still use the ASM 5 visitor API.")
    (license license:bsd-3)))

(define java-apache-ivy-2.2.0
  (package
    (inherit java-apache-ivy)
    (version "2.2.0")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://archive.apache.org/dist/ant/ivy/"
                           version "/apache-ivy-" version "-src.tar.gz"))
       (sha256
        (base32 "1502dg7cpwxjy379ns7qhk4ra11d28fs81apvgymp0livyli50rk"))))
    (arguments
     (substitute-keyword-arguments (package-arguments java-apache-ivy)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (add-after 'unpack 'patch-bouncycastle-api
             (lambda* (#:key inputs #:allow-other-keys)
               (substitute*
                   "src/java/org/apache/ivy/plugins/signer/bouncycastle/OpenPGPSignatureGenerator.java"
                 (("\r") ""))
               (invoke "patch" "--force" "--no-backup-if-mismatch"
                       "--ignore-whitespace" "-p1" "--input"
                       (assoc-ref inputs "ivy-bouncycastle-patch"))))))))
    (native-inputs
     `(("ivy-bouncycastle-patch"
        ,(local-file
          "patches/java-apache-ivy-2.2.0-port-to-latest-bouncycastle.patch"))))))

(define java-guava-17
  (package
    (inherit java-guava)
    (version "17.0")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/google/guava/")
             (commit (string-append "v" version))))
       (file-name (git-file-name "java-guava" version))
       (sha256
        (base32 "1nly4cmzl5zkcd3gaaapclmc8723zv9v9pfg4bnlhxnbx52xdj4b"))))
    (arguments
     `(#:make-flags (list "-Dant.build.javac.target=1.7")
       #:jdk ,icedtea-7
       ,@(substitute-keyword-arguments (package-arguments java-guava)
           ((#:phases phases)
            `(modify-phases ,phases
               (add-before 'build 'remove-ijrer-imports
                 (lambda _
                   (substitute* (find-files "." "\\.java$")
                     (("import org.codehaus.mojo.animal_sniffer.IgnoreJRERequirement;")
                      ""))))
               (delete 'install-listenablefuture-stub))))))))

(define java-kryo-2.20
  (package
    (inherit (@@ (gradle) java-kryo-2))
    (version "2.20")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/EsotericSoftware/kryo/archive/refs/tags/kryo-"
             version ".tar.gz"))
       (file-name (string-append "java-kryo-" version ".tar.gz"))
       (sha256
        (base32 "0lksmx0iddjfszrknghn8ijpqhix2blrd0db1irmayz7p5p6rvas"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (arguments
     (substitute-keyword-arguments (package-arguments (@@ (gradle) java-kryo-2))
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (replace 'generate-pom.xml
             (generate-pom.xml "pom.xml"
               "com.esotericsoftware.kryo" "kryo" ,version
               #:dependencies
               '(("com.esotericsoftware" "reflectasm"
                  ,(package-version (this-package-input "java-reflectasm")))
                 ("com.esotericsoftware" "minlog"
                  ,(package-version (this-package-input "java-minlog")))
                 ("org.objenesis" "objenesis"
                 ,(package-version (this-package-input "java-objenesis"))))))))))))

(define java-cglib-3.2.5
  (package
    (inherit java-cglib)
    (version "3.2.5")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/cglib/cglib")
             (commit "RELEASE_3_2_5")))
       (file-name (git-file-name "java-cglib" version))
       (sha256
        (base32 "0861m3n6vyhhgdcchqi38zqnwscwz6k5kz0vfnwgzp6gcylgvqwv"))))))

(define java-objenesis-1.2
  (package
    (inherit java-objenesis)
    (version "1.2")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/easymock/objenesis")
             (commit version)))
       (file-name (git-file-name "java-objenesis" version))
       (sha256
        (base32 "14x7izxg9nm69mjwxnh06rh7445yx625dm9b9c23ndjgc20gya13"))))
    (arguments
     `(#:tests? #f
       #:jar-name "objenesis.jar"
       #:source-dir "main/src"
       #:test-dir "main/test"
       #:phases
       (modify-phases %standard-phases
         (add-after 'configure 'set-source-encoding
           (lambda _
             (substitute* "build.xml"
               (("<javac ")
                "<javac encoding=\"ISO-8859-1\" "))
             #t)))))))

(define java-jhighlight-1.0
  (package
    (name "java-jhighlight")
    (version "1.0")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://repo1.maven.org/maven2/com/uwyn/jhighlight/"
             version "/jhighlight-" version "-sources.jar"))
       (file-name (string-append name "-" version "-sources.jar"))
       (sha256
        (base32 "0m7y3skhr54rp07k7gzmb2769ql3shvj2hrl7389jyv28mvvsxi0"))))
    (build-system ant-build-system)
    (native-inputs
     (list java-classpathx-servletapi))
    (arguments
     `(#:tests? #f
       #:jar-name "jhighlight.jar"
       #:source-dir "."
       #:phases
       (modify-phases %standard-phases
         (add-before 'build 'copy-resources
           (lambda _
             (mkdir-p "build/classes")
             (for-each (lambda (file)
                         (copy-file (string-append "src/" file)
                                    (string-append "build/classes/" file)))
                       '("JHIGHLIGHT_VERSION" "jhighlight.properties"))))
         (add-before 'install 'generate-pom.xml
           (generate-pom.xml "pom.xml"
             "com.uwyn" "jhighlight" ,version))
         (replace 'install
           (install-from-pom "pom.xml")))))
    (home-page "https://jhighlight.dev.java.net/")
    (synopsis "Embeddable pure Java syntax highlighting library")
	(description
	 "JHighlight is an embeddable pure Java syntax highlighting library that
supports Java, HTML, XHTML, XML and LZX languages and outputs to XHTML.")
	(license (list license:cddl1.0 license:lgpl2.1+))))

(define java-commons-io-2.2
  (package
    (inherit java-commons-io)
    (version "2.2")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://archive.apache.org/dist/commons/io/source/"
             "commons-io-" version "-src.tar.gz"))
       (sha256
        (base32 "1f4bqq98bayb5jl9fjnmrvf4ry8x9g9v3hrx6yhdmkrr4yjyh9ax"))))
    (arguments
     (substitute-keyword-arguments (package-arguments java-commons-io)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (add-before 'check 'copy-test-resources
             (lambda _
               (copy-recursively "src/test/resources"
                                 "target/test-classes")))))))
    (propagated-inputs
     (list apache-commons-parent-pom-24))))

(define java-jsr305-1.3.9
  (package
    (inherit java-jsr305)
    (version "1.3.9")
    (source
     (origin
       ;; Gitiles archives contain download-time timestamps.
       (method git-fetch)
       (uri (git-reference
             (url "https://chromium.googlesource.com/external/jsr-305")
             (commit "151fd3976210c6b79117e30b02aee86a20ff5c7f")))
       (file-name (git-file-name "jsr305" version))
       (sha256
        (base32 "0vr8lmbl51sv83dpw59nylcdwb41bsqkhjgir7ma4pw4ls4ryf1g"))))
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda _
             (mkdir-p "build/classes")
             (apply invoke "javac"
                    "-source" "1.5"
                    "-target" "1.5"
                    "-d" "build/classes"
                    (find-files "ri/src/main/java" "\\.java$"))
             (invoke "jar" "-cf" "jsr305.jar"
                     "-C" "build/classes" ".")))
         (add-before 'install 'create-pom
           (generate-pom.xml "pom.xml"
             "com.google.code.findbugs" "jsr305" ,version))
         (replace 'install
           (install-from-pom "pom.xml")))))))

(define java-slf4j-parent-1.7.10
  (package
    (inherit java-slf4j-api)
    (name "java-slf4j-parent")
    (version "1.7.10")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/qos-ch/slf4j/archive/refs/tags/v_"
             version ".tar.gz"))
       (sha256
        (base32 "1qjylalmf07373ypda40bclgi38mpgd7n8kmxxa6b20345jmrswa"))
       (modules '((guix build utils)))
       (snippet
        '(begin
           (for-each delete-file (find-files "." "\\.jar$"))
           #t))))
    (native-inputs '())
    (propagated-inputs '())
    (arguments
     `(#:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'build)
         (delete 'configure)
         (replace 'install
           (install-pom-file "pom.xml")))))))

(define java-slf4j-api-1.7.10
  (package
    (inherit java-slf4j-api)
    (version (package-version java-slf4j-parent-1.7.10))
    (source (package-source java-slf4j-parent-1.7.10))
    (arguments
     (substitute-keyword-arguments (package-arguments java-slf4j-api)
       ((#:test-exclude exclude '("**/Abstract*.java"))
        ;; Ant's JUnit 3 runner ignores the benchmark's JUnit 4 @Ignore.
        (cons "**/MessageFormatterPerfTest.java" exclude))))
    (propagated-inputs
     (list java-slf4j-parent-1.7.10))))

(define java-slf4j-jdk14-1.7.10
  (package
    (inherit (@@ (gradle) java-slf4j-jdk14))
    (version (package-version java-slf4j-parent-1.7.10))
    (source (package-source java-slf4j-parent-1.7.10))
    (propagated-inputs
     (list java-slf4j-api-1.7.10))))

(define java-jcl-over-slf4j-1.7.10
  (package
    (inherit (@@ (gradle) java-jcl-over-slf4j))
    (version (package-version java-slf4j-parent-1.7.10))
    (source (package-source java-slf4j-parent-1.7.10))
    (propagated-inputs
     (list java-slf4j-api-1.7.10))
    (native-inputs
     (list java-junit
           java-commons-logging-minimal
           java-slf4j-jdk14-1.7.10))))

(define java-httpcomponents-httpclient-4.4.1
  (maven-source-jar-package
   "java-httpcomponents-httpclient" "org.apache.httpcomponents"
   "httpclient" "4.4.1"
   %httpclient-4.4.1-sources-sha256
   (list java-commons-codec-1.6
         java-httpcomponents-httpcore-4.4.4
         java-jcl-over-slf4j-1.7.10)))

(define java-aws-java-sdk-core-1.11.6
  (maven-source-jar-package
   "java-aws-java-sdk-core" "com.amazonaws" "aws-java-sdk-core" "1.11.6"
   %aws-java-sdk-core-1.11.6-sources-sha256
   (list java-commons-codec-1.6
         java-commons-logging-minimal
         java-fasterxml-jackson-annotations-2.6.6
         java-fasterxml-jackson-core-2.6.6
         java-fasterxml-jackson-databind-2.6.6
         java-fasterxml-jackson-dataformat-cbor-2.6.6
         java-httpcomponents-httpclient-4.4.1
         java-httpcomponents-httpcore-4.4.4
         java-joda-time-2.8.2)))

(define java-aws-java-sdk-kms-1.11.6
  (maven-source-jar-package
   "java-aws-java-sdk-kms" "com.amazonaws" "aws-java-sdk-kms" "1.11.6"
   %aws-java-sdk-kms-1.11.6-sources-sha256
   (list java-aws-java-sdk-core-1.11.6
         java-commons-logging-minimal
         java-fasterxml-jackson-core-2.6.6)))

(define java-aws-java-sdk-s3-1.11.6
  (maven-source-jar-package
   "java-aws-java-sdk-s3" "com.amazonaws" "aws-java-sdk-s3" "1.11.6"
   %aws-java-sdk-s3-1.11.6-sources-sha256
   (list java-aws-java-sdk-core-1.11.6
         java-aws-java-sdk-kms-1.11.6
         java-commons-logging-minimal
         java-fasterxml-jackson-annotations-2.6.6
         java-fasterxml-jackson-core-2.6.6
         java-fasterxml-jackson-databind-2.6.6
         java-httpcomponents-httpclient-4.4.1
         java-httpcomponents-httpcore-4.4.4
         java-jsr305-1.3.9
         java-joda-time-2.8.2)))

(define java-jcommander-1.12
  (maven-source-jar-package
   "java-jcommander" "com.beust" "jcommander" "1.12"
   %jcommander-1.12-sources-sha256
   '()))

(define java-snakeyaml-1.6
  (maven-source-jar-package
   "java-snakeyaml" "org.yaml" "snakeyaml" "1.6"
   %snakeyaml-1.6-sources-sha256
   '()))

(define java-bsh-2.0b4
  (package
    (inherit java-bsh)
    (version "2.0b4")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://archive.debian.org/debian/pool/main/b/bsh/bsh_"
                           version ".orig.tar.gz"))
       (sha256
        (base32 "1xs0wgk49psza8zx3km1zyvzp6i4ykm02f1yl7glzbv797dn8skp"))
       (modules '((guix build utils)))
       (snippet '(for-each delete-file (find-files "." "\\.jar$")))))
    (arguments
     (list #:build-target "jarall"
           #:tests? #f               ;The distribution uses interactive tests.
           #:make-flags
           '(list "-DDATE=" "-Dexclude-bsf=" "-Djjtree.notRequired=true"
                  "-Djavacc.notRequired=true")
           #:phases
           #~(modify-phases %standard-phases
               (replace 'install
                 (lambda _
                   (let ((lib (string-append #$output "/share/java")))
                     (install-file "dist/bsh-2.0b4.jar" lib)))))))
    (native-inputs '())
    (license license:lgpl2.1+)))

(define java-testng-6.3.1
  (maven-source-jar-package
   "java-testng" "org.testng" "testng" "6.3.1"
   %testng-6.3.1-sources-sha256
   (list ant-1.9.6
         java-bsh-2.0b4
         java-guice
         java-jcommander-1.12
         java-junit
         java-snakeyaml-1.6)))

(define java-google-http-client-1.22.0
  (maven-source-jar-package
   "java-google-http-client" "com.google.http-client"
   "google-http-client" "1.22.0"
   %google-http-client-1.22.0-sources-sha256
   (list java-commons-codec-1.6
         java-guava-17
         java-httpcomponents-httpclient-4.4.1
         java-httpcomponents-httpcore-4.4.4
         java-jsr305-1.3.9)))

(define java-google-http-client-jackson2-1.22.0
  (maven-source-jar-package
   "java-google-http-client-jackson2" "com.google.http-client"
   "google-http-client-jackson2" "1.22.0"
   %google-http-client-jackson2-1.22.0-sources-sha256
   (list java-fasterxml-jackson-core-2.6.6
         java-google-http-client-1.22.0)))

(define java-google-oauth-client-1.22.0
  (maven-source-jar-package
   "java-google-oauth-client" "com.google.oauth-client"
   "google-oauth-client" "1.22.0"
   %google-oauth-client-1.22.0-sources-sha256
   (list java-google-http-client-1.22.0
         java-jsr305-1.3.9)))

(define java-google-api-client-1.22.0
  (maven-source-jar-package
   "java-google-api-client" "com.google.api-client"
   "google-api-client" "1.22.0"
   %google-api-client-1.22.0-sources-sha256
   (list java-commons-codec-1.6
         java-google-http-client-1.22.0
         java-google-http-client-jackson2-1.22.0
         java-google-oauth-client-1.22.0
         java-guava-17)))

(define java-google-api-services-storage-v1-rev78-1.22.0
  (maven-source-jar-package
   "java-google-api-services-storage" "com.google.apis"
   "google-api-services-storage" "v1-rev78-1.22.0"
   %google-api-services-storage-v1-rev78-1.22.0-sources-sha256
   (list java-google-api-client-1.22.0
         java-google-http-client-1.22.0
         java-google-http-client-jackson2-1.22.0
         java-google-oauth-client-1.22.0)))

(define java-jul-to-slf4j-1.7.10
  (package
    (inherit (@@ (gradle) java-jul-to-slf4j))
    (version (package-version java-slf4j-parent-1.7.10))
    (source (package-source java-slf4j-parent-1.7.10))
    (propagated-inputs
     (list java-slf4j-api-1.7.10))))

(define java-log4j-over-slf4j-1.7.10
  (package
    (inherit (@@ (gradle) java-log4j-over-slf4j))
    (version (package-version java-slf4j-parent-1.7.10))
    (source (package-source java-slf4j-parent-1.7.10))
    (propagated-inputs
     (list java-slf4j-api-1.7.10))
    (native-inputs
     (list java-junit
           java-log4j-api
           java-slf4j-jdk14-1.7.10))))

(define gradle-4.2.1-bootstrap-with-ant
  (package
    (inherit (@@ (gradle) gradle-bootstrap-with-ant))
    (name "gradle-bootstrap-with-ant")
    (version %gradle-4.2.1-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/gradle/gradle/archive/refs/tags/v"
             %gradle-4.2.1-version ".tar.gz"))
       (file-name (string-append "gradle-" %gradle-4.2.1-version ".tar.gz"))
       (sha256
        (base32 %gradle-4.2.1-sha256))
       (patches
        '("vendor/gradle-guix/patches/gradle-bootstrap-4.5.1-single-jar.patch"
          "patches/gradle-4.2.1-ant-bootstrap-ide.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (propagated-inputs
     (modify-inputs
         (package-propagated-inputs (@@ (gradle) gradle-bootstrap-with-ant))
       (delete "groovy" "groovy-ant")
       (replace "java-asm" java-asm)
       (replace "java-asm-commons" java-asm-commons-6)
       (replace "java-apache-ivy" java-apache-ivy-2.2.0)
       (replace "java-kryo" java-kryo-2.20)
       (prepend groovy-all-2.4.12
                java-asm-tree-6
                java-guava-17
                java-javax-inject
                antlr2
                java-commons-cli
                (@@ (gradle) java-jansi-1)
                java-jline-2
                java-xstream
                java-commons-bsf
                java-classpathx-servletapi
                (@@ (gnu packages java) java-qdox-1.12))))
    (arguments
     (substitute-keyword-arguments
         (package-arguments (@@ (gradle) gradle-bootstrap-with-ant))
       ((#:jdk _ #f) icedtea-8)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (add-after 'prepare-merged-sources
                      'prepare-gradle-4.2.1-bootstrap-ide
             (lambda _
               (letrec ((copy-gradle-subproject
                         (lambda (directory)
                           (copy-recursively
                            directory "merged-src"
                            #:copy-file
                            (lambda (source target)
                              (if (file-exists? target)
                                  (begin
                                    (let ((target-port (open-file target "a")))
                                      (newline target-port)
                                      (call-with-input-file source
                                        (lambda (source-port)
                                          (let loop ((char (read-char source-port)))
                                            (unless (eof-object? char)
                                              (display char target-port)
                                              (loop (read-char source-port))))))
                                      (close target-port))
                                    #t)
                                  (copy-file source target)))))))
                 (for-each copy-gradle-subproject
                           '("subprojects/build-init"
                             "subprojects/ear"
                             "subprojects/ide"
                             "subprojects/wrapper"))
                 ;; This class needs the Scala projects, which are built by Gradle.
                 (delete-file
                  "merged-src/src/main/java/org/gradle/plugins/ide/idea/internal/IdeaScalaConfigurer.java"))))
           (add-after 'generate-build-receipt
                      'generate-gradle-4.2.1-build-receipt
             (lambda _
               (call-with-output-file
                   "build/classes/org/gradle/build-receipt.properties"
                 (lambda (port)
                   (display
                    (string-append
                     "commitId=" ,%gradle-4.2.1-commit "\n"
                     "buildTimestampIso=unknown\n"
                     "versionNumber=" ,%gradle-4.2.1-version
                     "-bootstrap-0\n")
                    port)))))))))
    (description
     "This package bootstraps Gradle 4.2.1 with Ant into a single Gradle jar.
It is the first Gradle stage used by the Kotlin 1.1.x bootstrap chain.")))

(define gradle-package-with-gradle-4.2.1-bootstrap
  ((package-input-rewriting
    `((,(@@ (gradle) gradle-bootstrap-with-ant)
       . ,gradle-4.2.1-bootstrap-with-ant)))
   gradle-package))

(define gradle-kotlin-dsl-0.11.1
  (package
    (name "gradle-kotlin-dsl")
    (version %gradle-kotlin-dsl-0.11.1-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/gradle/kotlin-dsl/archive/refs/tags/v"
             %gradle-kotlin-dsl-0.11.1-version ".tar.gz"))
       (sha256
        (base32 %gradle-kotlin-dsl-0.11.1-sha256))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file
                             (find-files "." ".*\\.(class|jar|zip)$"))
                   #t))))
    (build-system ant-build-system)
    (native-inputs
     (list gradle-package
           groovy
           intellij-annotations-172
           kotlin-1.1.4-3))
    (arguments
     `(#:modules ((guix build ant-build-system)
                  (guix build java-utils)
                  (guix build utils)
                  (srfi srfi-1)
                  (srfi srfi-13))
       #:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let* ((classes "build/classes")
                    (generated "build/generated")
                    (jars "build/jars")
                    (kotlin-lib (string-append (assoc-ref inputs "kotlin")
                                               "/lib"))
                    (compiler-embeddable-jar
                     (string-append kotlin-lib
                                    "/kotlin-compiler-embeddable.jar"))
                    (sam-with-receiver-jar
                     (string-append
                      kotlin-lib
                      "/kotlin-sam-with-receiver-compiler-plugin.jar"))
	                    (kotlin-classpath
	                     (string-join (find-files kotlin-lib "\\.jar$") ":"))
	                    (kotlin-build-classpath
	                     (filter
	                      (lambda (jar)
	                        (not
	                         (member (basename jar)
	                                 '("kotlin-compiler.jar"
	                                   "kotlin-compiler-embeddable.jar"
	                                   "sam-with-receiver-compiler-plugin.jar"
	                                   "kotlin-sam-with-receiver-compiler-plugin.jar"))))
	                      (find-files kotlin-lib "\\.jar$")))
	                    (classpath
		                     (string-join
		                      (append (find-files (assoc-ref inputs "gradle") "\\.jar$")
		                              (find-files (assoc-ref inputs "groovy") "\\.jar$")
		                              kotlin-build-classpath
		                              (list compiler-embeddable-jar
		                                    sam-with-receiver-jar)
		                              (find-files (assoc-ref inputs "intellij-annotations")
		                                          "\\.jar$"))
		                      ":")))
               (define (compile-kotlin output . source-directories)
                 (mkdir-p output)
                 (let ((sources (append-map
                                 (lambda (directory)
                                   (find-files directory "\\.kt$"))
                                 source-directories)))
                   (apply invoke "java" "-cp" kotlin-classpath
                          "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                          "-no-stdlib" "-no-reflect"
                          "-Xskip-runtime-version-check"
                          "-Xjsr305=strict"
                          "-Xcoroutines=enable"
                          "-cp" classpath
                          "-d" output
                          sources)))
               (define (make-jar jar-name classes-directory)
                 (invoke "jar" "cf" (string-append jars "/" jar-name)
                         "-C" classes-directory "."))
               (define (copy-resources source target)
                 (when (file-exists? source)
                   (copy-recursively source target)))
               (define (write-kotlin-dependency-extensions)
                 (let ((output (string-append
                                generated
                                "/org/gradle/kotlin/dsl/"
                                "KotlinDependencyExtensions.kt")))
                   (mkdir-p (dirname output))
                   (call-with-output-file output
                     (lambda (port)
                       (format port
                               "package org.gradle.kotlin.dsl~%~
~%~
import org.gradle.api.artifacts.dsl.DependencyHandler~%~
import org.gradle.api.artifacts.dsl.RepositoryHandler~%~
import org.gradle.api.artifacts.repositories.ArtifactRepository~%~
import org.gradle.plugin.use.PluginDependenciesSpec~%~
import org.gradle.plugin.use.PluginDependencySpec~%~
~%~
val embeddedKotlinVersion = \"1.1.4-3\"~%~
~%~
@Deprecated(\"Will be removed in 1.0\")~%~
fun RepositoryHandler.gradleScriptKotlin(): ArtifactRepository =~%~
    maven { it.setUrl(\"https://repo.gradle.org/gradle/repo\") }~%~
~%~
fun DependencyHandler.kotlin(module: String, version: String? = null): Any =~%~
    \"org.jetbrains.kotlin:kotlin-$module:${version ?: embeddedKotlinVersion}\"~%~
~%~
@Deprecated(\"Will be removed in 1.0\", ReplaceWith(\"kotlin(module, version)\"))~%~
fun DependencyHandler.kotlinModule(module: String, version: String? = null): Any =~%~
    kotlin(module, version)~%~
~%~
fun PluginDependenciesSpec.kotlin(module: String, version: String? = null): PluginDependencySpec =~%~
    id(\"org.jetbrains.kotlin.$module\") version (version ?: embeddedKotlinVersion)~%~
~%~
val PluginDependenciesSpec.`embedded-kotlin`: PluginDependencySpec~%~
    get() = id(\"org.gradle.kotlin.embedded-kotlin\") version \"0.11.2\"~%~
~%~
val PluginDependenciesSpec.`kotlin-dsl`: PluginDependencySpec~%~
    get() = id(\"org.gradle.kotlin.kotlin-dsl\") version \"0.11.2\"~%")))))
               (mkdir-p jars)
               (mkdir-p generated)
               (compile-kotlin (string-append classes "/tooling-models")
                               "tooling-models/src/main/kotlin")
               (make-jar "gradle-kotlin-dsl-tooling-models-0.11.1.jar"
                         (string-append classes "/tooling-models"))
               (set! classpath
                     (string-append
                      classpath
                      ":build/jars/gradle-kotlin-dsl-tooling-models-0.11.1.jar"))
               (write-kotlin-dependency-extensions)
               (compile-kotlin (string-append classes "/provider")
                               "provider/src/main/kotlin"
                               generated)
               (copy-resources "provider/src/main/resources"
                               (string-append classes "/provider"))
               (call-with-output-file
                   (string-append classes
                                  "/provider/gradle-kotlin-dsl-classpath.properties")
                 (lambda (port)
                   (display
                    (string-append
                     "projects=\n"
                     "runtime=gradle-kotlin-dsl-tooling-models-0.11.1.jar,"
                     "kotlin-stdlib-" ,%gradle-4.2.1-kotlin-version ".jar,"
                     "kotlin-reflect-" ,%gradle-4.2.1-kotlin-version ".jar,"
                     "kotlin-script-runtime-" ,%gradle-4.2.1-kotlin-version ".jar,"
                     "kotlin-compiler-embeddable-" ,%gradle-4.2.1-kotlin-version ".jar,"
                     "kotlin-sam-with-receiver-compiler-plugin-" ,%gradle-4.2.1-kotlin-version ".jar,"
                     "annotations-13.0.jar\n")
                    port)))
               (make-jar "gradle-kotlin-dsl-0.11.1.jar"
                         (string-append classes "/provider"))
               (set! classpath
                     (string-append
                      classpath ":build/jars/gradle-kotlin-dsl-0.11.1.jar"))
               (compile-kotlin (string-append classes "/tooling-builders")
                               "tooling-builders/src/main/kotlin")
               (copy-resources "tooling-builders/src/main/resources"
                               (string-append classes "/tooling-builders"))
               (call-with-output-file
                   (string-append
                    classes
                    "/tooling-builders/"
                    "gradle-kotlin-dsl-tooling-builders-classpath.properties")
                 (lambda (port)
                   (display
                    (string-append "projects=gradle-kotlin-dsl\n"
                                   "runtime=gradle-kotlin-dsl-tooling-models-0.11.1.jar\n")
                    port)))
               (make-jar "gradle-kotlin-dsl-tooling-builders-0.11.1.jar"
                         (string-append classes "/tooling-builders"))
               (call-with-output-file
                   (string-append
                    classes
                    "/tooling-models/"
                    "gradle-kotlin-dsl-tooling-models-classpath.properties")
                 (lambda (port)
                   (display "projects=\nruntime=\n" port)))
               (make-jar "gradle-kotlin-dsl-tooling-models-0.11.1.jar"
                         (string-append classes "/tooling-models")))))
         (replace 'install
           (lambda* (#:key inputs outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (lib (string-append out "/lib"))
                    (m2 (string-append out "/lib/m2"))
                    (kotlin-lib (string-append (assoc-ref inputs "kotlin")
                                               "/lib")))
               (define (group-path group)
                 (string-map (lambda (c)
                               (if (char=? c #\.) #\/ c))
                             group))
               (define (artifact-base group artifact version)
                 (string-append m2 "/" (group-path group) "/" artifact "/"
                                version "/" artifact "-" version))
               (define (write-pom group artifact version dependencies)
                 (call-with-output-file
                     (string-append (artifact-base group artifact version)
                                    ".pom")
                   (lambda (port)
                     (format port
                             "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>~a</groupId>~%~
  <artifactId>~a</artifactId>~%~
  <version>~a</version>~%"
                             group artifact version)
                     (unless (null? dependencies)
                       (display "  <dependencies>\n" port)
                       (for-each
                        (lambda (dependency)
                          (format port
                                  "    <dependency><groupId>~a</groupId><artifactId>~a</artifactId><version>~a</version></dependency>~%"
                                  (list-ref dependency 0)
                                  (list-ref dependency 1)
                                  (list-ref dependency 2)))
                        dependencies)
                       (display "  </dependencies>\n" port))
                     (display "</project>\n" port))))
               (define (install-artifact group artifact version jar dependencies)
                 (let ((base (artifact-base group artifact version)))
                   (mkdir-p (dirname base))
                   (copy-file jar (string-append base ".jar"))
                   (write-pom group artifact version dependencies)))
               (define (install-lib jar)
                 (copy-file (string-append "build/jars/" jar)
                            (string-append lib "/" jar)))
               (mkdir-p lib)
               (for-each
                install-lib
                '("gradle-kotlin-dsl-0.11.1.jar"
                  "gradle-kotlin-dsl-tooling-builders-0.11.1.jar"
                  "gradle-kotlin-dsl-tooling-models-0.11.1.jar"))
               (install-artifact
                "org.gradle" "gradle-kotlin-dsl-tooling-models" "0.11.1"
                "build/jars/gradle-kotlin-dsl-tooling-models-0.11.1.jar"
                '())
               (install-artifact
                "org.gradle" "gradle-kotlin-dsl" "0.11.1"
                "build/jars/gradle-kotlin-dsl-0.11.1.jar"
                (list
                 (list "org.gradle" "gradle-kotlin-dsl-tooling-models" "0.11.1")
                 (list "org.jetbrains.kotlin" "kotlin-stdlib"
                       ,%gradle-4.2.1-kotlin-version)
                 (list "org.jetbrains.kotlin" "kotlin-reflect"
                       ,%gradle-4.2.1-kotlin-version)
                 (list "org.jetbrains.kotlin" "kotlin-script-runtime"
                       ,%gradle-4.2.1-kotlin-version)
                 (list "org.jetbrains.kotlin" "kotlin-compiler-embeddable"
                       ,%gradle-4.2.1-kotlin-version)
                 (list "org.jetbrains.kotlin"
                       "kotlin-sam-with-receiver-compiler-plugin"
                       ,%gradle-4.2.1-kotlin-version)))
               (install-artifact
                "org.gradle" "gradle-kotlin-dsl-tooling-builders" "0.11.1"
                "build/jars/gradle-kotlin-dsl-tooling-builders-0.11.1.jar"
                '(("org.gradle" "gradle-kotlin-dsl" "0.11.1")))
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-stdlib" ,%gradle-4.2.1-kotlin-version
                (string-append kotlin-lib "/kotlin-stdlib.jar")
                '(("org.jetbrains" "annotations" "13.0")))
               (install-artifact
                "org.jetbrains" "annotations" "13.0"
                (string-append (assoc-ref inputs "intellij-annotations")
                               "/share/java/intellij-annotations.jar")
                '())
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-reflect" ,%gradle-4.2.1-kotlin-version
                (string-append kotlin-lib "/kotlin-reflect.jar")
                (list
                 (list "org.jetbrains.kotlin" "kotlin-stdlib"
                       ,%gradle-4.2.1-kotlin-version)))
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-script-runtime" ,%gradle-4.2.1-kotlin-version
                (string-append kotlin-lib "/kotlin-script-runtime.jar")
                (list
                 (list "org.jetbrains.kotlin" "kotlin-stdlib"
                       ,%gradle-4.2.1-kotlin-version)))
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-compiler-embeddable"
                ,%gradle-4.2.1-kotlin-version
                (string-append kotlin-lib "/kotlin-compiler-embeddable.jar")
                (list
                 (list "org.jetbrains.kotlin" "kotlin-stdlib"
                       ,%gradle-4.2.1-kotlin-version)
                 (list "org.jetbrains.kotlin" "kotlin-script-runtime"
                       ,%gradle-4.2.1-kotlin-version)))
               (install-artifact
                "org.jetbrains.kotlin"
                "kotlin-sam-with-receiver-compiler-plugin"
                ,%gradle-4.2.1-kotlin-version
                (string-append
                 kotlin-lib "/kotlin-sam-with-receiver-compiler-plugin.jar")
	                (list
	                 (list "org.jetbrains.kotlin" "kotlin-compiler-embeddable"
	                       ,%gradle-4.2.1-kotlin-version))))))
         (delete 'generate-jar-indices)
         (delete 'reorder-jar-content))))
    (home-page "https://github.com/gradle/kotlin-dsl")
    (synopsis "Gradle Kotlin DSL runtime")
    (description
     "This package builds the Gradle Kotlin DSL runtime modules from source.")
    (license license:asl2.0)))

(define jmh-gradle-plugin-0.4.4
  (package
    (name "jmh-gradle-plugin")
    (version %jmh-gradle-plugin-0.4.4-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/melix/jmh-gradle-plugin/archive/refs/tags/"
             "RELEASE_0_4_4.tar.gz"))
       (file-name (string-append name "-" version ".tar.gz"))
       (sha256
        (base32 %jmh-gradle-plugin-0.4.4-sha256))
       (patches
        '("patches/jmh-gradle-plugin-0.4.4-groovy-3.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file
                             (find-files "." ".*\\.(class|jar|zip)$"))
                   #t))))
    (build-system ant-build-system)
    (native-inputs
     (list gradle-4.2.1-bootstrap-with-ant
           groovy
           java-javax-inject
           java-asm
           java-jmh))
    (propagated-inputs
     (list java-asm
           java-jmh))
    (arguments
     `(#:modules ((guix build ant-build-system)
                  (guix build utils))
       #:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let* ((classes "build/classes")
                    (gradle-api (or (assoc-ref inputs "gradle")
                                    (assoc-ref inputs "gradle-bootstrap-with-ant")))
                    (classpath
                     (string-join
                      (append (find-files gradle-api "\\.jar$")
                              (find-files (assoc-ref inputs "groovy") "\\.jar$")
                              (find-files (assoc-ref inputs "java-jmh") "\\.jar$")
                              (find-files (assoc-ref inputs "java-javax-inject")
                                          "\\.jar$"))
                      ":"))
                    (sources
                     (find-files "src/main/groovy" "\\.(groovy|java)$")))
               (mkdir-p classes)
               (apply invoke "groovyc" "-cp" classpath "-d" classes sources)
               (copy-recursively "src/main/resources"
                                 (string-append classes "/"))
               (invoke "jar" "cf"
                       (string-append "build/jmh-gradle-plugin-"
                                      ,%jmh-gradle-plugin-0.4.4-version
                                      ".jar")
                       "-C" classes "."))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (m2 (string-append out "/lib/m2"))
                    (artifact-dir
                     (string-append
                      m2 "/me/champeau/gradle/jmh-gradle-plugin/"
                      ,%jmh-gradle-plugin-0.4.4-version))
                    (artifact-base
                     (string-append artifact-dir "/jmh-gradle-plugin-"
                                    ,%jmh-gradle-plugin-0.4.4-version)))
               (mkdir-p artifact-dir)
               (copy-file
                (string-append "build/jmh-gradle-plugin-"
                               ,%jmh-gradle-plugin-0.4.4-version ".jar")
                (string-append artifact-base ".jar"))
               (call-with-output-file (string-append artifact-base ".pom")
                 (lambda (port)
                   (format port
                           "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>me.champeau.gradle</groupId>~%~
  <artifactId>jmh-gradle-plugin</artifactId>~%~
  <version>~a</version>~%~
  <dependencies>~%~
    <dependency><groupId>org.openjdk.jmh</groupId><artifactId>jmh-core</artifactId><version>~a</version></dependency>~%~
    <dependency><groupId>org.openjdk.jmh</groupId><artifactId>jmh-generator-bytecode</artifactId><version>~a</version></dependency>~%~
  </dependencies>~%~
</project>~%"
                           ,%jmh-gradle-plugin-0.4.4-version
                           ,(package-version java-jmh)
                           ,(package-version java-jmh))))))))))
    (home-page "https://github.com/melix/jmh-gradle-plugin")
    (synopsis "Gradle plugin for JMH benchmarks")
    (description
     "This package builds the JMH Gradle plugin from source and installs it
with Maven metadata for offline Gradle bootstrap builds.")
    (license license:asl2.0)))

(define (make-groovy-all-2.4 version hash synopsis description)
  (package
    (name "groovy-all")
    (version version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/apache/groovy/archive/refs/tags/GROOVY_"
             (string-map (lambda (chr)
                           (if (char=? chr #\.) #\_ chr))
	                         version)
	             ".tar.gz"))
	       (sha256
	        (base32 hash))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file
                             (find-files "." ".*\\.(class|jar|zip)$"))
                   #t))))
    (build-system ant-build-system)
	    (native-inputs
	     (list antlr2
	           (@@ (gnu packages groovy) java-groovy-bootstrap)
	           (@@ (gradle) java-jansi-1)
           (@@ (gnu packages java) java-qdox-1.12)
           java-apache-ivy
           java-asm-9
           java-asm-analysis-9
           java-asm-commons-9
           java-asm-tree-9
           java-asm-util-9
           java-classpathx-servletapi
           java-commons-bsf
           java-commons-cli
           java-commons-logging-minimal
           java-hamcrest-core
	           java-jline-2
	           java-jmock
	           java-junit
	           java-picocli
	           java-tunnelvisionlabs-antlr4-runtime
	           java-tunnelvisionlabs-antlr4-runtime-annotations
	           java-xstream
           java-xmlunit-legacy))
    (arguments
     `(#:modules ((guix build ant-build-system)
                  (guix build utils)
                  (srfi srfi-1))
       #:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let ((classes "target/classes")
                   (module-jars "build/module-jars"))
               (define (input-jars name)
                 (find-files (assoc-ref inputs name) "\\.jar$"))
               (define classpath
                 (string-join
                  (append
	                   (find-files (assoc-ref inputs "java-groovy-bootstrap") "\\.jar$")
                   (append-map input-jars
	                               '("antlr2"
                                 "ant"
                                 "java-apache-ivy"
                                 "java-asm"
                                 "java-asm-analysis"
                                 "java-asm-commons"
                                 "java-asm-tree"
                                 "java-asm-util"
                                 "java-classpathx-servletapi"
                                 "java-commons-bsf"
                                 "java-commons-cli"
                                 "java-commons-logging-minimal"
                                 "java-hamcrest-core"
                                 "java-jansi"
	                                 "java-jline"
	                                 "java-jmock"
	                                 "java-junit"
	                                 "java-picocli"
	                                 "java-qdox"
	                                 "java-tunnelvisionlabs-antlr4-runtime"
	                                 "java-tunnelvisionlabs-antlr4-runtime-annotations"
	                                 "java-xstream"
                                 "java-xmlunit-legacy")))
                  ":"))
               (define (copy-resources source target)
                 (when (file-exists? source)
                   (copy-recursively source target)))
	               (define (compile-sources source-root output classpath joint?)
		                 (let ((java-sources (find-files source-root "\\.java$"))
		                       (groovy-sources (find-files source-root "\\.groovy$")))
	                   (mkdir-p output)
	                   (if joint?
	                       (apply invoke "java" "-cp" classpath
	                              "org.codehaus.groovy.tools.FileSystemCompiler"
	                              "-cp" (string-append output ":" classpath)
	                              "-d" output
	                              "-j"
	                              (append java-sources groovy-sources))
	                       (begin
	                         (unless (null? java-sources)
	                     (apply invoke "javac"
	                            "-source" "7" "-target" "7"
	                            "-cp" classpath
	                            "-d" output
	                            java-sources))
	                         (unless (null? groovy-sources)
	                           (apply invoke "java" "-cp" classpath
	                                  "org.codehaus.groovy.tools.FileSystemCompiler"
	                                  "-cp" (string-append output ":" classpath)
	                                  "-d" output
	                                  groovy-sources))))))
	               (define (make-jar jar-name source-directory)
	                 (invoke "jar" "cf" jar-name "-C" source-directory "."))
	               (define (unpack-jar jar)
	                 (invoke "jar" "xf" jar))
	               (define (generate-exception-utils output)
	                 (let ((script "build/generate-exception-utils.groovy")
	                       (class-file
	                        (string-append
	                         output
	                         "/org/codehaus/groovy/runtime/ExceptionUtils.class")))
	                   (mkdir-p "build")
	                   (call-with-output-file script
	                     (lambda (port)
	                       (display
		                        "import java.io.FileOutputStream\n\
import org.objectweb.asm.*\n\
	import static org.objectweb.asm.Opcodes.*\n\
\n\
def classFile = new File(args[0])\n\
classFile.parentFile.mkdirs()\n\
\n\
ClassWriter cw = new ClassWriter(0)\n\
MethodVisitor mv\n\
\n\
cw.visit(V1_5, ACC_PUBLIC + ACC_SUPER,\n\
         'org/codehaus/groovy/runtime/ExceptionUtils', null,\n\
         'java/lang/Object', null)\n\
cw.visitSource('ExceptionUtils.java', null)\n\
\n\
mv = cw.visitMethod(ACC_PUBLIC, '<init>', '()V', null, null)\n\
mv.visitCode()\n\
Label l0 = new Label()\n\
mv.visitLabel(l0)\n\
mv.visitLineNumber(18, l0)\n\
mv.visitVarInsn(ALOAD, 0)\n\
mv.visitMethodInsn(INVOKESPECIAL, 'java/lang/Object', '<init>', '()V', false)\n\
mv.visitInsn(RETURN)\n\
Label l1 = new Label()\n\
mv.visitLabel(l1)\n\
mv.visitLocalVariable('this',\n\
                      'Lorg/codehaus/groovy/runtime/ExceptionUtils;',\n\
                      null, l0, l1, 0)\n\
mv.visitMaxs(1, 1)\n\
mv.visitEnd()\n\
\n\
mv = cw.visitMethod(ACC_PUBLIC + ACC_STATIC, 'sneakyThrow',\n\
                    '(Ljava/lang/Throwable;)V', null, null)\n\
mv.visitCode()\n\
Label l2 = new Label()\n\
mv.visitLabel(l2)\n\
mv.visitLineNumber(20, l2)\n\
mv.visitVarInsn(ALOAD, 0)\n\
mv.visitInsn(ATHROW)\n\
Label l3 = new Label()\n\
mv.visitLabel(l3)\n\
mv.visitLocalVariable('e', 'Ljava/lang/Throwable;', null, l2, l3, 0)\n\
mv.visitMaxs(1, 1)\n\
mv.visitEnd()\n\
\n\
	cw.visitEnd()\n\
	def stream = new FileOutputStream(classFile)\n\
	try {\n\
	    stream.write(cw.toByteArray())\n\
	} finally {\n\
	    stream.close()\n\
	}\n"
	                        port)))
	                   (invoke "java" "-cp" classpath
	                           "groovy.ui.GroovyMain" script class-file)))
	               (define extension-modules
	                 '(("groovy-jsr223"
	                    "org.codehaus.groovy.jsr223.ScriptExtensions"
	                    "org.codehaus.groovy.jsr223.ScriptStaticExtensions")
	                   ("groovy-nio"
	                    "org.codehaus.groovy.runtime.NioGroovyMethods"
	                    "")
	                   ("groovy-sql"
	                    "org.codehaus.groovy.runtime.SqlGroovyMethods"
	                    "")
	                   ("groovy-swing"
	                    "org.codehaus.groovy.runtime.SwingGroovyMethods"
	                    "")
	                   ("groovy-xml"
	                    "org.codehaus.groovy.runtime.XmlGroovyMethods"
	                    "")))
	               (define (write-extension-module-descriptor directory
	                                                          module-name
	                                                          extension-classes
	                                                          static-extension-classes)
	                 (let ((descriptor-directory
	                        (string-append directory "/META-INF/services")))
	                   (mkdir-p descriptor-directory)
	                   (call-with-output-file
	                       (string-append
	                        descriptor-directory
	                        "/org.codehaus.groovy.runtime.ExtensionModule")
	                     (lambda (port)
	                       (format port
	                               "# This is a generated file, do not edit~%~
moduleName=~a~%~
moduleVersion=~a~%~
extensionClasses=~a~%~
staticExtensionClasses=~a~%"
	                               module-name ,version
	                               extension-classes
	                               static-extension-classes)))))
	               (define (compile-module module)
	                 (let* ((source-root (string-append "subprojects/" module "/src/main"))
	                        (output (string-append "target/" module "/classes"))
	                        (module-classpath
                         (string-append
                          output ":" classes ":" classpath ":"
                          (string-join (find-files module-jars "\\.jar$") ":"))))
	                   (copy-resources (string-append source-root "/resources")
	                                   output)
	                   (let ((extension-module (assoc module extension-modules)))
	                     (when extension-module
	                       (write-extension-module-descriptor
	                        output module
	                        (cadr extension-module)
	                        (caddr extension-module))))
		                   (compile-sources source-root output module-classpath
		                                    (member module '("groovy-console")))
	                   (make-jar (string-append module-jars "/" module ".jar")
                             output)))
               (mkdir-p classes)
               (mkdir-p module-jars)
               (with-directory-excursion "src/main/org/codehaus/groovy/antlr/java"
                 (invoke "antlr" "java.g"))
               (mkdir-p "src/main/org/codehaus/groovy/antlr/parser")
               (with-directory-excursion "src/main/org/codehaus/groovy/antlr/parser"
                 (invoke "antlr" "../groovy.g"))
               (copy-resources "src/main/META-INF"
                               (string-append classes "/META-INF"))
               (substitute*
                   (string-append classes
                                  "/META-INF/groovy-release-info.properties")
	                 (("#ImplementationVersion#") ,version)
	                 (("#BundleVersion#") ,version)
	                 (("#BuildDate#") "1970-01-01")
	                 (("#BuildTime#") "00:00:00"))
	               (generate-exception-utils classes)
		               (compile-sources "src/main" classes classpath #f)
               (invoke "java" "-cp" (string-append classes ":" classpath)
                       "org.codehaus.groovy.tools.DgmConverter"
                       "--info" classes)
               (make-jar "build/groovy-core.jar" classes)
               (for-each compile-module
                         '("groovy-xml"
                           "groovy-templates"
                           "groovy-swing"
                           "groovy-docgenerator"
                           "groovy-groovydoc"
                           "groovy-ant"
                           "groovy-json"
                           "groovy-test"
                           "groovy-nio"
                           "groovy-jmx"
                           "groovy-bsf"
                           "groovy-sql"
                           "groovy-jsr223"
                           "groovy-servlet"
                           "groovy-console"
                           "groovy-groovysh"))
               (mkdir-p "build/groovy-all")
               (with-directory-excursion "build/groovy-all"
                 (invoke "jar" "xf" "../groovy-core.jar")
                 (for-each (lambda (jar)
                             (invoke "jar" "xf" jar))
                           (find-files "../module-jars" "\\.jar$"))
		                 (for-each unpack-jar
		                           (append-map input-jars
		                                       '("antlr2"
		                                         "java-asm"
		                                         "java-asm-analysis"
		                                         "java-asm-commons"
		                                         "java-asm-tree"
		                                         "java-asm-util"))))
	               (write-extension-module-descriptor
	                "build/groovy-all" "groovy-all"
	                (string-join (map cadr extension-modules) ",")
	                "org.codehaus.groovy.jsr223.ScriptStaticExtensions")
	               (make-jar (string-append "build/groovy-all-" ,version ".jar")
		                         "build/groovy-all"))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (m2 (string-append out "/lib/m2/org/codehaus/groovy/"
                                       "groovy-all/" ,version))
                    (jar (string-append m2 "/groovy-all-" ,version ".jar"))
                    (pom (string-append m2 "/groovy-all-" ,version ".pom")))
               (mkdir-p m2)
               (copy-file (string-append "build/groovy-all-" ,version ".jar")
                          jar)
               (call-with-output-file pom
                 (lambda (port)
                   (format port
                           "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xsi:schemaLocation=\"http://maven.apache.org/POM/4.0.0 https://maven.apache.org/xsd/maven-4.0.0.xsd\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>org.codehaus.groovy</groupId>~%~
  <artifactId>groovy-all</artifactId>~%~
  <version>~a</version>~%~
  <dependencies>~%~
    <dependency><groupId>antlr</groupId><artifactId>antlr</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>org.ow2.asm</groupId><artifactId>asm</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>org.ow2.asm</groupId><artifactId>asm-analysis</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>org.ow2.asm</groupId><artifactId>asm-commons</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>org.ow2.asm</groupId><artifactId>asm-tree</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>org.ow2.asm</groupId><artifactId>asm-util</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>commons-cli</groupId><artifactId>commons-cli</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>org.fusesource.jansi</groupId><artifactId>jansi</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>jline</groupId><artifactId>jline</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>org.apache.ant</groupId><artifactId>ant</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>org.apache.ivy</groupId><artifactId>ivy</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>com.thoughtworks.xstream</groupId><artifactId>xstream</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>bsf</groupId><artifactId>bsf</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>commons-logging</groupId><artifactId>commons-logging</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>javax.servlet</groupId><artifactId>servlet-api</artifactId><version>~a</version><optional>true</optional></dependency>~%~
    <dependency><groupId>com.thoughtworks.qdox</groupId><artifactId>qdox</artifactId><version>~a</version><optional>true</optional></dependency>~%~
  </dependencies>~%~
</project>~%"
                           ,version
                           ,(package-version antlr2)
                           ,(package-version java-asm-9)
                           ,(package-version java-asm-analysis-9)
                           ,(package-version java-asm-commons-9)
                           ,(package-version java-asm-tree-9)
                           ,(package-version java-asm-util-9)
                           ,(package-version java-commons-cli)
                           ,(package-version (@@ (gradle) java-jansi-1))
                           ,(package-version java-jline-2)
                           ,(package-version ant)
                           ,(package-version java-apache-ivy)
                           ,(package-version java-xstream)
                           ,(package-version java-commons-bsf)
                           ,(package-version java-commons-logging-minimal)
                           ,(package-version java-classpathx-servletapi)
                           ,(package-version
	                             (@@ (gnu packages java) java-qdox-1.12)))))))))))
    (home-page "https://groovy-lang.org/")
    (synopsis synopsis)
    (description description)
    (license license:asl2.0)))

(define groovy-all-2.4.1
  (make-groovy-all-2.4
   %groovy-2.4.1-version
   %groovy-2.4.1-sha256
   "Groovy all-in-one jar for Spock 1.0"
   "This package builds the Groovy 2.4.1 core and modules from source and
installs a Maven-compatible groovy-all artifact for Spock 1.0."))

(define groovy-all-2.4.12
  (make-groovy-all-2.4
   %groovy-2.4.12-version
   %groovy-2.4.12-sha256
   "Groovy all-in-one jar for Gradle 4.2.1"
   "This package builds the Groovy 2.4.12 core and modules from source and
installs a Maven-compatible groovy-all artifact for offline Gradle builds."))

(define groovy-spock-core-1-0
  (let ((spock-version "1.0-groovy-2.4"))
    (package
    (name "groovy-spock-core")
    (version spock-version)
    (source
     (origin
       (method url-fetch)
       (uri "https://github.com/spockframework/spock/archive/refs/tags/spock-1.0.tar.gz")
       (file-name "groovy-spock-core-1.0.tar.gz")
       (sha256
        (base32 %spock-1-0-sha256))
       (modules '((guix build utils)))
       (snippet
        '(begin
           (for-each delete-file
                     (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
           #t))))
    (build-system ant-build-system)
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:jar-name "spock-core.jar"
	       #:source-dir "spock-core/src/main"
	       #:phases
	       (modify-phases %standard-phases
	         (add-before 'build 'patch-build-xml
	           (lambda _
	             (use-modules (ice-9 regex)
	                          (ice-9 textual-ports))
	             (let* ((rx (make-regexp
	                         "<javac ([^>]+)>(([^/]+(/[^j])?)*)</javac>"))
                    (text (call-with-input-file "build.xml" get-string-all))
                    (patched
                     (regexp-substitute/global
                      #f rx text
                      'pre
                      "<taskdef name=\"groovyc\" "
                      "classname=\"org.codehaus.groovy.ant.Groovyc\" "
                      "classpathref=\"classpath\"/>"
                      "<groovyc " 1 " fork=\"true\">"
                      2
                      "<javac debug=\"true\" " 1 ">"
                      2
                      "</javac></groovyc>"
                      'post)))
	               (call-with-output-file "build.xml"
	                 (lambda (port)
	                   (display patched port))))))
         (add-after 'build 'copy-resources
           (lambda _
             (substitute* (find-files "spock-core/src/main/resources" ".*")
               (("@version@") ,spock-version)
               (("@minGroovyVersion@") "2.4.0")
               (("@maxGroovyVersion@") "2.9.99"))
             (copy-recursively "spock-core/src/main/resources" "build/classes")
             (invoke "ant" "jar")))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (m2 (string-append out "/lib/m2/org/spockframework/"
                                       "spock-core/" ,spock-version))
                    (jar (string-append m2 "/spock-core-" ,spock-version ".jar"))
                    (pom (string-append m2 "/spock-core-" ,spock-version ".pom")))
               (mkdir-p m2)
               (copy-file "build/jar/spock-core.jar" jar)
               (call-with-output-file pom
                 (lambda (port)
                   (format port
                           "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>org.spockframework</groupId>~%~
  <artifactId>spock-core</artifactId>~%~
  <version>~a</version>~%~
  <dependencies>~%~
	    <dependency><groupId>org.codehaus.groovy</groupId><artifactId>groovy-all</artifactId><version>2.4.1</version></dependency>~%~
    <dependency><groupId>junit</groupId><artifactId>junit</artifactId><version>4.12</version></dependency>~%~
    <dependency><groupId>org.hamcrest</groupId><artifactId>hamcrest-library</artifactId><version>1.3</version></dependency>~%~
    <dependency><groupId>org.ow2.asm</groupId><artifactId>asm-all</artifactId><version>5.0.3</version></dependency>~%~
	    <dependency><groupId>cglib</groupId><artifactId>cglib</artifactId><version>3.2.5</version></dependency>~%~
	    <dependency><groupId>org.objenesis</groupId><artifactId>objenesis</artifactId><version>1.2</version></dependency>~%~
  </dependencies>~%~
</project>~%"
	                           ,spock-version)))))))))
    (native-inputs
	     (list groovy-all-2.4.1
           antlr2
           java-asm-all-5
	           java-cglib-3.2.5
           java-commons-cli
           java-hamcrest-library
           java-junit
	           java-objenesis-1.2))
    (home-page "https://spockframework.org/")
    (synopsis "BDD-style testing framework for Java and Groovy")
    (description
     "Spock is a testing and specification framework for Java and Groovy.
This package provides spock-core 1.0 for Groovy 2.4, as required by the
Gradle 4.2.x bootstrap chain.")
    (license license:asl2.0))))

(define gradle-4.2.1
  (package
    (inherit gradle-package-with-gradle-4.2.1-bootstrap)
    (name "gradle")
    (version %gradle-4.2.1-version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/gradle/gradle/archive/refs/tags/v"
             %gradle-4.2.1-version ".tar.gz"))
       (file-name (string-append "gradle-" %gradle-4.2.1-version ".tar.gz"))
       (sha256
        (base32 %gradle-4.2.1-sha256))
	       (patches
	        '("vendor/gradle-guix/patches/gradle-4.5.1-symlink-during-install.patch"
	          "vendor/gradle-guix/patches/gradle-4.5.1-reproducible-artifacts.patch"
		          "patches/gradle-4.2.1-bootstrap-code-quality.patch"
		          "patches/gradle-4.2.1-bootstrap-buildsrc-dependencies.patch"
		          "patches/gradle-4.2.1-bootstrap-performance-tests.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|zip)$"))
                   #t))))
	    (native-inputs
	     (cons (list "compile-jdk" icedtea-8 "jdk")
	      (modify-inputs
           (package-native-inputs gradle-package-with-gradle-4.2.1-bootstrap)
	       (replace "ant" ant-1.9.6)
	       (append gradle-4.2.1-bootstrap-with-ant
	               java-guava-patched-20
	               gradle-doc-font-artifacts
	               java-kryo-2.20
	               java-asm
	               java-asm-all-5
	               java-asm-tree-6
		               java-asm-commons-6
	               groovy-all-2.4.12
	                       groovy-spock-core-1-0
		               jmh-gradle-plugin-0.4.4
		               java-bouncycastle-1.57
		               java-apache-ivy-2.2.0
		               java-gson-2.7
		               java-geronimo-xbean-reflect-3.4
		               java-jhighlight-1.0
		               java-commons-codec-1.6
		               java-commons-compress-1.14
		               java-commons-io-2.2
                       java-findbugs-2.0.1
                       gradle-zinc-maven
                       gradle-native-platform-linux-libraries
		               java-jsr305-1.3.9
                               java-jsch-0.1.54
                               java-jzlib-1.1.3
		               java-jatl-0.2.2
		               java-httpcomponents-httpclient-4.4.1
		               java-httpcomponents-httpcore-4.4.4
		               java-jcifs-1.3.17
		               java-nekohtml-1.9.14
                               java-xerces-2.9.1
                               java-xml-apis-1.3.04
		               java-aws-java-sdk-core-1.11.6
		               java-aws-java-sdk-kms-1.11.6
		               java-aws-java-sdk-s3-1.11.6
		               java-fasterxml-jackson-annotations-2.6.6
		               java-fasterxml-jackson-core-2.6.6
		               java-fasterxml-jackson-dataformat-cbor-2.6.6
		               java-fasterxml-jackson-databind-2.6.6
		               java-google-api-client-1.22.0
		               java-google-api-services-storage-v1-rev78-1.22.0
		               java-google-http-client-1.22.0
		               java-google-http-client-jackson2-1.22.0
		               java-google-oauth-client-1.22.0
		               java-joda-time-2.8.2
                               java-testng-6.3.1
                               java-bsh-2.0b4
                               java-hamcrest-core
                               java-jcommander-1.12
                               java-snakeyaml-1.6
		               java-plexus-classworlds-2.4
		               java-plexus-component-annotations-1.5.5
		               java-plexus-container-default-1.5.5
		               java-plexus-interpolation-1.14
		               java-plexus-sec-dispatcher-1.3
		               java-plexus-utils
		               maven-wagon-file-2.4
		               maven-wagon-http-2.4
		               maven-wagon-http-shared4-2.4
		               maven-wagon-provider-api-2.4
		               java-sonatype-aether-connector-wagon-1.13.1
		               java-jansi-1.14
		               java-jcl-over-slf4j-1.7.10
		               java-jul-to-slf4j-1.7.10
		               java-log4j-over-slf4j-1.7.10
		               java-slf4j-api-1.7.10
		               maven-3.0.4-aether-provider
		               maven-3.0.4-artifact
		               maven-3.0.4-compat
		               maven-3.0.4-core
		               maven-3.0.4-model
		               maven-3.0.4-model-builder
		               maven-3.0.4-plugin-api
		               maven-3.0.4-repository-metadata
		               maven-3.0.4-settings
		               maven-3.0.4-settings-builder
		               js-jquery-min-1.11.0
               gradle-kotlin-dsl-0.11.1
               ruby-asciidoctor))))
    (arguments
     (substitute-keyword-arguments
         (package-arguments gradle-package-with-gradle-4.2.1-bootstrap)
       ((#:phases phases '%standard-phases)
        `(modify-phases ,phases
           (delete 'rename-kts-build-files)
           (replace 'remove-complex-dependencies
             (lambda _
               ;; The distribution builds the original Scala and IDE plugins.
               ;; These buildSrc tasks need release tooling or CI services.
               (for-each delete-file
                         '("buildSrc/src/main/groovy/org/gradle/build/docs/CacheableAsciidoctorTask.groovy"
                           "buildSrc/src/main/groovy/org/gradle/testing/DistributedPerformanceTest.groovy"
                           "buildSrc/src/main/groovy/org/gradle/testing/PerformanceTest.java"))
               (for-each delete-file-recursively
                         '("buildSrc/src/main/groovy/org/gradle/binarycompatibility"
                           "buildSrc/src/test/groovy/org/gradle/binarycompatibility"
                           "buildSrc/src/main/groovy/org/gradle/testing/performance"
                           "buildSrc/src/test/groovy/org/gradle/testing/performance"))
               (substitute* (find-files "." "\\.gradle$")
                 ((" crossVersionTest[A-Za-z]+ " all)
                  (string-append "// " all)))))
           (add-before 'build 'omit-xcode
             (lambda _
               (with-directory-excursion "subprojects/ide-native"
                 (substitute* "ide-native.gradle"
                   (("    compile libraries\\.plist\n") ""))
                 (for-each delete-file
                           '("src/main/java/org/gradle/api/internal/PropertyListTransformer.java"
                             "src/main/java/org/gradle/plugins/ide/api/PropertyListGeneratorTask.java"
                             "src/main/java/org/gradle/plugins/ide/internal/generator/PropertyListPersistableConfigurationObject.java"
                             "src/main/resources/META-INF/gradle-plugins/org.gradle.xcode.properties"
                             "src/main/resources/META-INF/services/org.gradle.internal.service.scopes.PluginServiceRegistry"))
                 (for-each delete-file-recursively
                           '("src/main/java/org/gradle/ide/xcode"
                             "src/test/groovy/org/gradle/ide/xcode"
                             "src/testFixtures/groovy/org/gradle/ide/xcode")))))

           (replace 'patch-asm-version
             (lambda _
	               (substitute* "gradle/dependencies.gradle"
	                 (("libraries\\.asm =  'org\\.ow2\\.asm:asm-debug-all:6\\.0_ALPHA'")
	                  (string-append
	                   "libraries.asm = 'org.ow2.asm:asm:"
	                   ,(package-version java-asm)
	                   "'\n"
	                   "libraries.asm_all = 'org.ow2.asm:asm-all:"
	                   ,(package-version java-asm-all-5)
	                   "'\n"
	                   "libraries.asm_commons = 'org.ow2.asm:asm-commons:"
	                   ,(package-version java-asm-commons-6)
	                   "'\n"
	                   "libraries.asm_tree = 'org.ow2.asm:asm-tree:"
	                   ,(package-version java-asm-tree-6)
	                   "'\n"
	                   "libraries.asm_util = 'org.ow2.asm:asm-util:"
	                   ,(package-version java-asm)
	                   "'\n"
	                   "libraries.asm_analysis = 'org.ow2.asm:asm-analysis:"
	                   ,(package-version java-asm)
	                   "'"))
	                 (("if \\(details\\.requested\\.group == 'org\\.ow2\\.asm'\\) \\{")
	                  (string-append
	                   "if (details.requested.name == 'asm-all') {\n"
	                   "                details.useTarget(libraries.asm_all)\n"
	                   "            } else if (details.requested.name == 'asm-commons') {\n"
	                   "                details.useTarget(libraries.asm_commons)\n"
	                   "            } else if (details.requested.name == 'asm-tree') {\n"
	                   "                details.useTarget(libraries.asm_tree)\n"
	                   "            } else if (details.requested.name == 'asm-util') {\n"
	                   "                details.useTarget(libraries.asm)\n"
	                   "            } else if (details.requested.name == 'asm-analysis') {\n"
	                   "                details.useTarget(libraries.asm)\n"
	                   "            } else if (details.requested.group == 'org.ow2.asm') {")))))
           (replace 'force-local-groovy
             (lambda _
               (substitute* (filter
                              (lambda (path)
                                (not (string-suffix?
                                      "gradle/dependencies.gradle" path)))
                              (find-files "." "\\.gradle$"))
                 (("libraries.javaParser")
                  "localGroovy()")
                 (("libraries.spock" all)
                  (string-append "localGroovy()," all)))))
           (replace 'patch-versions
             (lambda _
               (substitute* "gradle/dependencies.gradle"
                         (("junit:junit:4\\.12@jar")
                          "junit:junit:4.12")
                         ;; Guix's Modello-generated readers use the newer
                         ;; Plexus XML pull parser API.
                         (("org\\.codehaus\\.plexus:plexus-utils:2\\.0\\.6@jar")
                          (string-append "org.codehaus.plexus:plexus-utils:"
                                         ,(package-version java-plexus-utils)
                                         "@jar"))
                         (("commons-cli:commons-cli:1\\.2@jar")
                          (string-append "commons-cli:commons-cli:"
                                         ,(package-version java-commons-cli)
                                         "@jar"))
                         (("dependencies\\.module\\('biz\\.aQute\\.bnd:biz\\.aQute\\.bndlib:3\\.4\\.0'\\)")
                          (string-append
                           "dependencies.module('biz.aQute.bnd:biz.aQute.bndlib:"
                           ,(package-version java-aqute-bndlib)
                           "') { dependency 'biz.aQute.bnd:biz.aQute.bndlib.libg:"
                           ,(package-version java-aqute-libg)
                           "' }"))
	                 (("com\\.google\\.guava:guava-jdk5:17\\.0@jar")
	                  (string-append "com.google.guava:guava:"
	                                 ,(package-version java-guava-patched-20)
	                                 "@jar")))
                       (substitute* "subprojects/maven/maven.gradle"
                         (("org\\.sonatype\\.pmaven:pmaven-(common|groovy):0\\.8-20100325@jar"
                           _ module)
                          (string-append
                           "org.sonatype.pmaven:pmaven-" module ":"
                           ,(package-version (@@ (gradle) maven-sonatype-polyglot-common))
                           "@jar")))
                       (substitute* "subprojects/javascript/javascript.gradle"
                         (("org\\.mozilla:rhino:1\\.7R3")
                          (string-append
                           "org.mozilla:rhino:"
                           ,(package-version (@ (gnu packages javascript) rhino)))))
                       (call-with-output-file "gradle/guix-api-macro.rb"
                         (lambda (port)
                           (display
                            "require 'asciidoctor/extensions'\nrequire 'cgi'\n\nclass GradleApiInlineMacro < Asciidoctor::Extensions::InlineMacroProcessor\n  use_dsl\n  named :api\n\n  def process(parent, target, attrs)\n    class_name, method = target.split('#', 2)\n    element = %(<apilink class=\"#{CGI.escapeHTML(class_name)}\")\n    element += %( method=\"#{CGI.escapeHTML(method.gsub(/\\\\s*,\\\\s*/, ', '))}\") if method\n    create_inline_pass(parent, element + ' />')\n  end\nend\n\nAsciidoctor::Extensions.register do\n  inline_macro GradleApiInlineMacro\nend\n"
                            port)))
               (substitute* "buildSrc/build.gradle"
                 (("com\\.google\\.guava:guava-jdk5:14\\.0\\.1@jar")
                  (string-append "com.google.guava:guava:"
                                 ,(package-version java-guava-patched-20)
                                 "@jar")))))
		           (add-before 'prepare-build-environment 'prepare-gradle-4.2.1-local-build
		             (lambda* (#:key inputs #:allow-other-keys)
                   (let ((bootstrap-jar
                          (string-append
                           (assoc-ref inputs "gradle-bootstrap-with-ant")
                           "/share/java/gradle.jar")))
		               (substitute* (find-files "." "\\.gradle$")
		                 (("maven \\{ url 'https://repo\\.gradle\\.org/gradle/libs-releases' \\}")
		                  "mavenLocal()")
		                 (("maven \\{ url 'https://repo\\.gradle\\.org/gradle/libs-milestones' \\}")
		                  "mavenLocal()")
		                 (("maven \\{ url \"https://repo\\.gradle\\.org/gradle/libs-snapshots\" \\}")
		                  "mavenLocal()")
		                 (("maven \\{ url \"https://plugins\\.gradle\\.org/m2/?\" \\}")
		                  "mavenLocal()")
		                 (("maven \\{ url \"https://plugins\\.gradle\\.org/m2/?/\" \\}")
		                  "mavenLocal()"))
		               (substitute* "buildSrc/build.gradle"
                         (("compile 'org\\.ow2\\.asm:asm-all:[^']+'")
                          "compile files('guix-asm.jar')")
		                 (("compile \"org\\.jsoup:jsoup:\\[1\\.6\\.3, 2\\)\"")
		                  "compile \"org.jsoup:jsoup:1.10.3\"")
		                 (("compile \"org\\.jsoup:jsoup:1\\.6\\.3\"")
		                  "compile \"org.jsoup:jsoup:1.10.3\"")
		                 (("'org\\.spockframework:spock-core:\\[1\\.0-groovy-2\\.4, 2\\)@jar'")
		                  "'org.spockframework:spock-core:1.0-groovy-2.4@jar'")
		                 (("cglib:cglib-nodep:\\[3\\.2\\.5, 4\\)")
		                  "cglib:cglib:3.2.5")
		                 (("repositories \\{[[:space:]]*maven \\{ url 'https://repo\\.gradle\\.org/gradle/libs-releases' \\}[[:space:]]*maven \\{ url \"https://repo\\.gradle\\.org/gradle/libs-snapshots\" \\}[[:space:]]*maven \\{ url \"https://plugins\\.gradle\\.org/m2/\" \\}[[:space:]]*\\}")
		                  "repositories {\n    clear()\n    mavenLocal()\n}"))
                     (let ((port (open-file "buildSrc/build.gradle" "a")))
                       (display
                        (string-append
                         "\n"
                         "tasks.withType(Test) {\n"
                         "    executable = '" ,icedtea-8 "/bin/java'\n"
                         "    environment 'JAVA_HOME', '" ,icedtea-8 "'\n"
                         "}\n")
                        port)
                       (close-port port))
		               (substitute* "gradle/jmh.gradle"
		                 (("url \"https://plugins\\.gradle\\.org/m2/\"")
		                  "url new File(System.getProperty(\"user.home\"), \".m2/repository\").toURI()")
		                 (("jmh \\{")
		                  (string-append
		                   "jmh {\n"
		                   "    jmhVersion = '"
		                   ,(package-version java-jmh)
		                   "'")))
		               (substitute* "gradle/testSetup.gradle"
		                 (("offline: gradle\\.startParameter\\.offline")
		                  "offline: true"))
                       (substitute* "gradle/dependencies.gradle"
                         (("libraries\\.asm = 'org\\.ow2\\.asm:asm:[^']+'")
                          (string-append "libraries.asm = 'org.ow2.asm:asm:"
                                         ,(package-version java-asm) "'"))
                         (("libraries\\.asm_all = 'org\\.ow2\\.asm:asm-all:[^']+'")
                          (string-append "libraries.asm_all = 'org.ow2.asm:asm-all:"
                                         ,(package-version java-asm-all-5) "'"))
                         (("libraries\\.asm_commons = 'org\\.ow2\\.asm:asm-commons:[^']+'")
                          (string-append
                           "libraries.asm_commons = 'org.ow2.asm:asm-commons:"
                           ,(package-version java-asm-commons-6) "'"))
                         (("libraries\\.asm_tree = 'org\\.ow2\\.asm:asm-tree:[^']+'")
                          (string-append
                           "libraries.asm_tree = 'org.ow2.asm:asm-tree:"
                           ,(package-version java-asm-tree-6) "'"))
                         (("libraries\\.asm_util = 'org\\.ow2\\.asm:asm-util:[^']+'")
                          (string-append "libraries.asm_util = 'org.ow2.asm:asm-util:"
                                         ,(package-version java-asm) "'"))
                         (("libraries\\.asm_analysis = 'org\\.ow2\\.asm:asm-analysis:[^']+'")
                          (string-append
                           "libraries.asm_analysis = 'org.ow2.asm:asm-analysis:"
                           ,(package-version java-asm) "'")))
		               (substitute* "gradle/dependencies.gradle"
		                 (("            \\} else if \\(details\\.requested\\.group == 'cglib'\\) \\{\\n                details\\.useTarget\\(libraries\\.cglib\\)\\n            \\}")
		                  (string-append
		                   "            } else if (details.requested.group == 'cglib') {\n"
		                   "                details.useTarget(libraries.cglib)\n"
		                   "            } else if (details.requested.group == 'org.sonatype.aether') {\n"
		                   "                details.useTarget(\"${details.requested.group}:${details.requested.name}:1.13.1\")\n"
		                   "            }")))
		               (substitute* "subprojects/docs/docs.gradle"
		                 (("import org\\.gradle\\.build\\.docs\\.CacheableAsciidoctorTask\n")
		                  "")
		                 (("apply plugin: 'org\\.asciidoctor\\.convert'\n")
		                  "")
			                 (("tasks\\.withType\\(CacheableAsciidoctorTask\\) \\{")
			                  "if (false) {")
			                 (("tasks\\.remove\\(asciidoctor\\)")
			                  "")
			                 (("task userguideAsciidoc\\(type: CacheableAsciidoctorTask\\) \\{")
			                  "task userguideAsciidoc {")
			                 (("    sourceDir = userguideSrcDir")
                          "    inputs.dir userguideSrcDir\n    outputs.dir asciidocOutputDir")
			                 (("    sources \\{ include '\\*\\.adoc' \\}")
                          (string-append
                           "    doLast {\n"
                           "        mkdir asciidocOutputDir\n"
                           "        def apiMacro = new File(rootProject.projectDir, 'gradle/guix-api-macro.rb')\n"
                           "        fileTree(userguideSrcDir) { include '*.adoc' }.files.each { source ->\n"
                           "            exec {\n"
                           "                executable = 'asciidoctor'\n"
                           "                args '-b', 'docbook5', '-d', 'book', '-D', asciidocOutputDir.absolutePath,\n"
                           "                    '-r', apiMacro.absolutePath, '-a', 'website=http://www.gradle.org',\n"
                           "                    source.absolutePath\n"
                           "            }\n"
                           "        }\n"
                           "    }"))
			                 (("    outputDir = asciidocOutputDir")
			                  "")
		                 (("task checkstyleApi\\(type: Checkstyle\\) \\{")
		                  "task checkstyleApi {")
		                 (("    source javadocAll\\.source")
		                  "    enabled = false")
		                 (("    configFile = new File\\(checkstyle\\.configDir, \"checkstyle-api\\.xml\"\\)")
		                  "")
		                 (("    classpath = files\\(\\)")
		                  "")
		                 (("    reports\\.xml\\.destination = file\\(\"\\$checkstyle\\.reportsDir/checkstyle-api\\.xml\"\\)")
		                  ""))
			               (substitute* "subprojects/docs/src/transforms/release-notes.gradle"
			                 (("mavenCentral\\(\\)")
			                  "mavenLocal()"))
		               (substitute* "subprojects/distributions/distributions.gradle"
		                 (("apply from: 'binary-compatibility\\.gradle'")
		                  "// Guix bootstrap does not run Japicmp binary compatibility checks."))
		               (substitute* "gradle/taskProperties.gradle"
		                 (("validator\\.outputFile = \"\\$buildDir/reports/task-properties/report\\.txt\"")
		                  "validator.outputFile = file(\"$buildDir/reports/task-properties/report.txt\")"))
		               (substitute* "subprojects/tooling-api/tooling-api.gradle"
		                 (("// GradleConnector entry point requires Java 5")
		                  "import org.gradle.ShadedJar\n\n// GradleConnector entry point requires Java 5"))
               (substitute* "settings.gradle"
                 (("apply from: new File\\(settingsDir, 'gradle/remoteHttpCacheSettings\\.gradle'\\)")
                  "// Guix builds must not contact the remote build cache.")
                 (("include 'internalPerformanceTesting'")
                  "// Guix bootstrap omits remote performance test projects.")
                 (("include 'internalAndroidPerformanceTesting'")
                  "// Guix bootstrap omits Android performance test projects.")
                 (("include 'performance'")
                  "// Guix bootstrap omits remote performance test projects.")
                 (("include 'buildScanPerformance'")
                  "// Guix bootstrap omits build scan performance test projects."))
               (mkdir-p "build")
               (call-with-output-file "build/all-released-versions.json"
                 (lambda (port)
                   (display
                    "[
  {\"version\":\"4.2.1\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"4.1\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"4.0.2\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"3.5.1\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"3.4.1\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"3.3\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"3.2.1\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"3.1\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"3.0\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"2.14.1\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"2.13\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"2.12\",\"broken\":false,\"snapshot\":false,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false},
  {\"version\":\"4.2.1\",\"broken\":false,\"snapshot\":true,\"nightly\":false,\"rcFor\":\"\",\"activeRc\":false}
]
"
                    port)))
               (call-with-output-file "init.gradle"
                 (lambda (port)
	                   (display
	                    (string-append
	                     "gradle.rootProject {
    it.ext.remoteBuildCacheEnabled = false
}
gradle.projectsEvaluated {
    allprojects {
        buildscript {
            repositories {
                clear()
                mavenLocal()
            }
        }
	        repositories {
	            clear()
	            mavenLocal()
	        }
            tasks.withType(Test).matching { !it.name.startsWith('java9') }.all {
                executable = '" ,icedtea-8 "/bin/java'\n"
                         "                environment 'JAVA_HOME', '" ,icedtea-8 "'\n"
                         "            }
	    }
	}
settingsEvaluated { settings ->
    settings.pluginManagement {
        repositories {
            maven {
                url = new File(System.getProperty('user.home'),
                               '.m2/repository').toURI()
            }
        }
    }
}
	")
		                   port))))))
		           (add-after 'prepare-build-environment 'stage-buildsrc-asm
                     (lambda* (#:key inputs #:allow-other-keys)
                       ;; The bootstrap's API classloader hides ASM, and
                       ;; buildSrc drops JAR paths already used by the launcher.
                       (copy-file
                        (search-input-file inputs
                         ,(string-append "/lib/m2/org/ow2/asm/asm/"
                                         (package-version java-asm) "/asm-"
                                         (package-version java-asm) ".jar"))
                        "buildSrc/guix-asm.jar")))
		           (add-after 'prepare-build-environment 'add-gradle-4.2.1-maven-metadata
		             (lambda _
		               (let* ((repository
		                       (string-append (getenv "TMP")
		                                      "/build-home/.m2/repository"))
	                      (guava-parent
	                       (string-append
	                        repository
	                        "/com/google/guava/guava-parent/"
	                        ,(package-version java-guava-patched-20)))
		                      (guava-parent-pom
		                       (string-append
		                        guava-parent "/guava-parent-"
		                        ,(package-version java-guava-patched-20)
		                        ".pom")))
				                 (define (install-local-artifact group artifact
				                                                version jar
				                                                . maybe-dependencies)
			                   (let* ((dependencies
                                      (if (null? maybe-dependencies)
                                          '()
                                          (car maybe-dependencies)))
                              (artifact-dir
			                           (string-append repository "/"
			                                          (string-map
			                                           (lambda (chr)
		                                             (if (char=? chr #\.) #\/ chr))
		                                           group)
		                                          "/" artifact "/" version))
		                          (artifact-base
		                           (string-append artifact-dir "/" artifact "-"
		                                          version))
		                          (artifact-jar
		                           (string-append artifact-base ".jar"))
		                          (artifact-pom
		                           (string-append artifact-base ".pom")))
		                     (mkdir-p artifact-dir)
		                     (unless (file-exists? artifact-jar)
		                       (copy-file jar artifact-jar))
		                     (unless (file-exists? artifact-pom)
		                       (call-with-output-file artifact-pom
		                         (lambda (port)
			                           (format port
			                                 "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>~a</groupId>~%~
  <artifactId>~a</artifactId>~%~
  <version>~a</version>~%"
			                                 group artifact version)
			                           (unless (null? dependencies)
			                             (format port
			                                     "  <dependencies>~%")
		                             (for-each
		                              (lambda (dependency)
		                                (format port
		                                        "    <dependency>~%      <groupId>~a</groupId>~%      <artifactId>~a</artifactId>~%      <version>~a</version>~%    </dependency>~%"
		                                        (list-ref dependency 0)
		                                        (list-ref dependency 1)
		                                        (list-ref dependency 2)))
		                              dependencies)
		                             (format port
		                                     "  </dependencies>~%"))
			                           (format port "</project>~%"))))))
		                 (define (install-local-pom group artifact version)
		                   (let* ((artifact-dir
		                           (string-append repository "/"
		                                          (string-map
		                                           (lambda (chr)
		                                             (if (char=? chr #\.) #\/ chr))
		                                           group)
		                                          "/" artifact "/" version))
		                          (artifact-pom
		                           (string-append artifact-dir "/" artifact "-"
		                                          version ".pom")))
		                     (mkdir-p artifact-dir)
		                     (unless (file-exists? artifact-pom)
		                       (call-with-output-file artifact-pom
		                         (lambda (port)
		                           (format port
		                                   "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>~a</groupId>~%~
  <artifactId>~a</artifactId>~%~
  <version>~a</version>~%~
  <packaging>pom</packaging>~%~
</project>~%"
		                                   group artifact version))))))
		                 (mkdir-p guava-parent)
		                 (call-with-output-file guava-parent-pom
		                   (lambda (port)
	                     (format port
	                             "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>com.google.guava</groupId>~%~
  <artifactId>guava-parent</artifactId>~%~
  <version>~a</version>~%~
  <packaging>pom</packaging>~%~
  <properties>~%~
    <animal.sniffer.version>1.14</animal.sniffer.version>~%~
  </properties>~%~
  <dependencyManagement>~%~
    <dependencies>~%~
      <dependency>~%~
        <groupId>com.google.code.findbugs</groupId>~%~
        <artifactId>jsr305</artifactId>~%~
        <version>3.0.1</version>~%~
      </dependency>~%~
      <dependency>~%~
        <groupId>com.google.errorprone</groupId>~%~
        <artifactId>error_prone_annotations</artifactId>~%~
        <version>2.0.12</version>~%~
      </dependency>~%~
      <dependency>~%~
        <groupId>com.google.j2objc</groupId>~%~
        <artifactId>j2objc-annotations</artifactId>~%~
        <version>1.1</version>~%~
      </dependency>~%~
    </dependencies>~%~
	  </dependencyManagement>~%~
	</project>~%"
		                             ,(package-version java-guava-patched-20))))
		                 (install-local-pom
		                  "org.apache.maven" "maven-parent" "21")
		                 (install-local-pom
		                  "org.apache.xbean" "xbean" "3.4")
		                 (install-local-artifact
		                  "org.apache.ant" "ant"
		                  ,(package-version ant-1.9.6)
		                  (string-append ,ant-1.9.6 "/lib/ant.jar"))
		                 (install-local-artifact
		                  "org.apache.ant" "ant-launcher"
		                  ,(package-version ant-1.9.6)
		                  (string-append ,ant-1.9.6 "/lib/ant-launcher.jar"))
		                 (install-local-artifact
		                  "cglib" "cglib" "3.2.5"
		                  (string-append ,java-cglib-3.2.5
		                                 "/share/java/cglib.jar"))
		                 (install-local-artifact
		                  "cglib" "cglib-nodep" "3.2.5"
		                  (string-append ,java-cglib-3.2.5
		                                 "/share/java/cglib.jar"))
			                 (install-local-artifact
			                  "org.objenesis" "objenesis" "1.2"
			                  (string-append ,java-objenesis-1.2
			                                 "/share/java/objenesis.jar"))
			                 (install-local-artifact
			                  "commons-logging" "commons-logging"
			                  ,(package-version java-commons-logging-minimal)
			                  (string-append ,java-commons-logging-minimal
			                                 "/share/java/commons-logging-minimal.jar"))
			                 (for-each
			                  (lambda (artifact)
			                    (install-local-artifact
			                     "org.bouncycastle" artifact
			                     ,(package-version java-bouncycastle-1.57)
			                     (string-append
			                      ,java-bouncycastle-1.57
			                      "/share/java/" artifact "-157.jar")))
			                  (list "bcpg-jdk15on" "bcprov-jdk15on"))
			                 (install-local-artifact
			                  "org.apache.ivy" "ivy"
			                  ,(package-version java-apache-ivy-2.2.0)
			                  (string-append ,java-apache-ivy-2.2.0
			                                 "/share/java/ivy.jar"))
			                 (install-local-artifact
			                  "com.jcraft" "jsch"
			                  ,(package-version java-jsch-0.1.54)
			                  (string-append ,java-jsch-0.1.54
			                                 "/share/java/jsch-"
			                                 ,(package-version java-jsch-0.1.54)
			                                 ".jar")
                                  '(("com.jcraft" "jzlib" "1.1.3")))
                                 (install-local-artifact
                                  "com.jcraft" "jzlib" "1.1.3"
                                  (string-append ,java-jzlib-1.1.3 "/share/java/jzlib.jar"))
			                 (install-local-artifact
			                  "com.google.code.gson" "gson"
			                  ,(package-version java-gson-2.7)
			                  (string-append ,java-gson-2.7
			                                 "/share/java/gson.jar"))
			                 (install-local-artifact
			                  "com.googlecode.jatl" "jatl"
			                  ,(package-version java-jatl-0.2.2)
			                  (string-append ,java-jatl-0.2.2
			                                 "/share/java/jatl.jar"))
			                 (install-local-artifact
			                  "org.apache.httpcomponents" "httpcore"
			                  ,(package-version
			                    java-httpcomponents-httpcore-4.4.4)
			                  (string-append
			                   ,java-httpcomponents-httpcore-4.4.4
			                   "/share/java/httpcore.jar"))
			                 (install-local-artifact
			                  "org.apache.httpcomponents" "httpclient"
			                  ,(package-version
			                    java-httpcomponents-httpclient-4.4.1)
			                  (string-append
			                   ,java-httpcomponents-httpclient-4.4.1
			                   "/share/java/httpclient.jar"))
			                 (install-local-artifact
			                  "org.samba.jcifs" "jcifs"
			                  ,(package-version java-jcifs-1.3.17)
			                  (string-append ,java-jcifs-1.3.17
			                                 "/share/java/jcifs.jar"))
			                 (install-local-artifact
			                  "xerces" "xercesImpl"
			                  ,(package-version java-xerces-2.9.1)
			                  (string-append ,java-xerces-2.9.1
			                                 "/share/java/xercesImpl.jar")
                                  '(("xml-apis" "xml-apis" "1.3.04")))
                                 (install-local-artifact
                                  "xml-apis" "xml-apis" "1.3.04"
                                  (string-append ,java-xml-apis-1.3.04 "/share/java/xml-apis.jar"))
				                 (install-local-artifact
				                  "net.sourceforge.nekohtml" "nekohtml"
				                  ,(package-version java-nekohtml-1.9.14)
				                  (string-append ,java-nekohtml-1.9.14
				                                 "/share/java/nekohtml.jar"))
				                 (install-local-artifact
				                  "com.fasterxml.jackson.core" "jackson-core"
				                  ,(package-version
				                    java-fasterxml-jackson-core-2.6.6)
				                  (string-append
				                   ,java-fasterxml-jackson-core-2.6.6
				                   "/share/java/jackson-core.jar"))
				                 (install-local-artifact
				                  "com.fasterxml.jackson.core" "jackson-annotations"
				                  ,(package-version
				                    java-fasterxml-jackson-annotations-2.6.6)
				                  (string-append
				                   ,java-fasterxml-jackson-annotations-2.6.6
				                   "/share/java/jackson-annotations.jar"))
				                 (install-local-artifact
				                  "com.fasterxml.jackson.core" "jackson-databind"
				                  ,(package-version
				                    java-fasterxml-jackson-databind-2.6.6)
				                  (string-append
				                   ,java-fasterxml-jackson-databind-2.6.6
				                   "/share/java/jackson-databind.jar")
				                  '(("com.fasterxml.jackson.core"
				                     "jackson-annotations" "2.6.6")
				                    ("com.fasterxml.jackson.core"
				                     "jackson-core" "2.6.6")))
				                 (install-local-artifact
				                  "joda-time" "joda-time"
				                  ,(package-version java-joda-time-2.8.2)
				                  (string-append ,java-joda-time-2.8.2
				                                 "/share/java/java-joda-time.jar"))
				                 (install-local-artifact
				                  "com.fasterxml.jackson.dataformat"
				                  "jackson-dataformat-cbor"
				                  ,(package-version
				                    java-fasterxml-jackson-dataformat-cbor-2.6.6)
				                  (string-append
				                   ,java-fasterxml-jackson-dataformat-cbor-2.6.6
				                   "/share/java/jackson-dataformat-cbor.jar")
				                  '(("com.fasterxml.jackson.core"
				                     "jackson-core" "2.6.6")))
				                 (install-local-artifact
				                  "com.amazonaws" "aws-java-sdk-core"
				                  ,(package-version
				                    java-aws-java-sdk-core-1.11.6)
				                  (string-append
				                   ,java-aws-java-sdk-core-1.11.6
				                   "/share/java/aws-java-sdk-core.jar"))
				                 (install-local-artifact
				                  "com.amazonaws" "aws-java-sdk-kms"
				                  ,(package-version
				                    java-aws-java-sdk-kms-1.11.6)
				                  (string-append
				                   ,java-aws-java-sdk-kms-1.11.6
				                   "/share/java/aws-java-sdk-kms.jar"))
				                 (install-local-artifact
				                  "com.amazonaws" "aws-java-sdk-s3"
				                  ,(package-version
				                    java-aws-java-sdk-s3-1.11.6)
				                  (string-append
				                   ,java-aws-java-sdk-s3-1.11.6
				                   "/share/java/aws-java-sdk-s3.jar"))
				                 (install-local-artifact
				                  "org.testng" "testng"
				                  ,(package-version java-testng-6.3.1)
				                  (string-append ,java-testng-6.3.1
				                                 "/share/java/testng.jar")
                                          '(("org.beanshell" "bsh" "2.0b4")
                                            ("com.beust" "jcommander" "1.12")
                                            ("org.yaml" "snakeyaml" "1.6")))
                                         (install-local-artifact
                                          "org.beanshell" "bsh" "2.0b4"
                                          (string-append ,java-bsh-2.0b4 "/share/java/bsh-2.0b4.jar"))
                                         (install-local-artifact
                                          "com.beust" "jcommander" "1.12"
                                          (string-append ,java-jcommander-1.12 "/share/java/jcommander.jar"))
                                         (install-local-artifact
                                          "org.yaml" "snakeyaml" "1.6"
                                          (string-append ,java-snakeyaml-1.6 "/share/java/snakeyaml.jar"))
                                         (let* ((group "net.rubygrapefruit")
                                                (version "0.14")
                                                (directory
                                                 (string-append repository
                                                  "/net/rubygrapefruit/native-platform/0.14/"))
                                                (artifact "native-platform")
                                                (jar (string-append directory artifact
                                                                    "-" version ".jar")))
                                           (for-each
                                            (lambda (platform)
                                              (let ((name (string-append artifact "-" platform)))
                                                (install-local-artifact
                                                 group name version
                                                 (string-append
                                                  ,gradle-native-platform-linux-libraries
                                                  "/share/java/" name ".jar"))))
                                            '("linux-amd64-ncurses5" "linux-i386"
                                              "linux-i386-ncurses5" "linux-i386-ncurses6"))
                                           (delete-file
                                            (string-append directory artifact "-" version ".pom"))
                                           (install-local-artifact
                                            group artifact version jar
                                            (map (lambda (platform)
                                                   (list group
                                                         (string-append artifact "-" platform)
                                                         version))
                                                 '("linux-amd64" "linux-amd64-ncurses5"
                                                   "linux-amd64-ncurses6" "linux-i386"
                                                   "linux-i386-ncurses5" "linux-i386-ncurses6"))))
				                 (install-local-artifact
				                  "com.google.http-client" "google-http-client"
				                  ,(package-version
				                    java-google-http-client-1.22.0)
				                  (string-append
				                   ,java-google-http-client-1.22.0
				                   "/share/java/google-http-client.jar"))
				                 (install-local-artifact
				                  "com.google.http-client"
				                  "google-http-client-jackson2"
				                  ,(package-version
				                    java-google-http-client-jackson2-1.22.0)
				                  (string-append
				                   ,java-google-http-client-jackson2-1.22.0
				                   "/share/java/google-http-client-jackson2.jar")
				                  '(("com.google.http-client"
				                     "google-http-client" "1.22.0")
				                    ("com.fasterxml.jackson.core"
				                     "jackson-core" "2.6.6")))
				                 (install-local-artifact
				                  "com.google.oauth-client" "google-oauth-client"
				                  ,(package-version
				                    java-google-oauth-client-1.22.0)
				                  (string-append
				                   ,java-google-oauth-client-1.22.0
				                   "/share/java/google-oauth-client.jar")
				                  '(("com.google.http-client"
				                     "google-http-client" "1.22.0")))
				                 (install-local-artifact
				                  "com.google.api-client" "google-api-client"
				                  ,(package-version
				                    java-google-api-client-1.22.0)
				                  (string-append
				                   ,java-google-api-client-1.22.0
				                   "/share/java/google-api-client.jar")
				                  '(("com.google.oauth-client"
				                     "google-oauth-client" "1.22.0")
				                    ("com.google.http-client"
				                     "google-http-client-jackson2" "1.22.0")
				                    ("com.google.http-client"
				                     "google-http-client" "1.22.0")))
				                 (install-local-artifact
				                  "com.google.apis"
				                  "google-api-services-storage"
				                  ,(package-version
				                    java-google-api-services-storage-v1-rev78-1.22.0)
				                  (string-append
				                   ,java-google-api-services-storage-v1-rev78-1.22.0
				                   "/share/java/google-api-services-storage.jar")
				                  '(("com.google.api-client"
				                     "google-api-client" "1.22.0")))
				                 (install-local-artifact
				                  "org.apache.xbean" "xbean-reflect"
				                  ,(package-version java-geronimo-xbean-reflect-3.4)
			                  (string-append
			                   ,java-geronimo-xbean-reflect-3.4
			                   "/lib/m2/org/apache/xbean/xbean-reflect/"
			                   ,(package-version java-geronimo-xbean-reflect-3.4)
			                   "/xbean-reflect-"
			                   ,(package-version java-geronimo-xbean-reflect-3.4)
			                   ".jar"))
			                 (install-local-artifact
			                  "org.codehaus.plexus" "plexus-interpolation"
			                  ,(package-version java-plexus-interpolation-1.14)
			                  (string-append
			                   ,java-plexus-interpolation-1.14
			                   "/share/java/plexus-interpolation.jar"))
			                 (install-local-artifact
			                  "org.codehaus.plexus"
			                  "plexus-component-annotations"
			                  ,(package-version
			                    java-plexus-component-annotations-1.5.5)
			                  (string-append
			                   ,java-plexus-component-annotations-1.5.5
			                   "/share/java/plexus-component-annotations.jar"))
			                 (install-local-artifact
			                  "org.codehaus.plexus" "plexus-container-default"
			                  ,(package-version
			                    java-plexus-container-default-1.5.5)
			                  (string-append
			                   ,java-plexus-container-default-1.5.5
			                   "/share/java/plexus-container-default.jar"))
			                 (install-local-artifact
			                  "org.codehaus.plexus" "plexus-classworlds"
			                  ,(package-version java-plexus-classworlds-2.4)
			                  (string-append ,java-plexus-classworlds-2.4
			                                 "/share/java/plexus-classworlds.jar"))
			                 (install-local-artifact
			                  "org.sonatype.plexus" "plexus-sec-dispatcher"
			                  ,(package-version java-plexus-sec-dispatcher-1.3)
			                  (string-append
			                   ,java-plexus-sec-dispatcher-1.3
			                   "/share/java/plexus-sec-dispatcher.jar"))
			                 (install-local-artifact
			                  "org.apache.maven.wagon" "wagon-provider-api"
			                  ,(package-version maven-wagon-provider-api-2.4)
			                  (string-append
			                   ,maven-wagon-provider-api-2.4
			                   "/share/java/wagon-provider-api.jar"))
			                 (install-local-artifact
			                  "org.apache.maven.wagon" "wagon-file"
			                  ,(package-version maven-wagon-file-2.4)
			                  (string-append ,maven-wagon-file-2.4
			                                 "/share/java/wagon-file.jar"))
			                 (install-local-artifact
			                  "org.apache.maven.wagon" "wagon-http"
			                  ,(package-version maven-wagon-http-2.4)
			                  (string-append ,maven-wagon-http-2.4
			                                 "/share/java/wagon-http.jar"))
			                 (install-local-artifact
			                  "org.apache.maven.wagon" "wagon-http-shared4"
			                  ,(package-version maven-wagon-http-shared4-2.4)
			                  (string-append
			                   ,maven-wagon-http-shared4-2.4
			                   "/share/java/wagon-http-shared4.jar"))
			                 (install-local-artifact
			                  "org.sonatype.aether" "aether-connector-wagon"
			                  ,(package-version
			                    java-sonatype-aether-connector-wagon-1.13.1)
				                  (string-append
				                   ,java-sonatype-aether-connector-wagon-1.13.1
				                   "/share/java/aether-connector-wagon.jar")))))
	           (replace 'build
	             (lambda* (#:key inputs outputs #:allow-other-keys)
                 (let* ((bootstrap-jar
                         (string-append
                          (assoc-ref inputs "gradle-bootstrap-with-ant")
                          "/share/java/gradle.jar"))
                        (repository
                         (string-append (getenv "TMP")
                                        "/build-home/.m2/repository")))
                   (define (repository-jars path)
                     (let ((directory (string-append repository "/" path)))
                       (if (file-exists? directory)
                           (find-files directory ".*\\.jar$")
                           '())))
                   (define launcher-classpath
                     (append
                      (list bootstrap-jar)
                      (apply append
                       (map
                       repository-jars
                       '("antlr/antlr/2.7.7"
                         "com/github/javaparser/javaparser-core/3.16.1"
                         "com/esotericsoftware/kryo/kryo/2.20"
                         "com/esotericsoftware/minlog"
                         "com/esotericsoftware/reflectasm"
                         "com/google/code/gson/gson/2.8.2"
                         "com/tunnelvisionlabs/antlr4-runtime/4.7.4"
                         "commons-cli/commons-cli/1.4"
                         "commons-codec/commons-codec/1.15"
                         "commons-collections/commons-collections/3.2.2"
                         "commons-io/commons-io/2.2"
                         "commons-lang/commons-lang/2.6"
                         "commons-logging/commons-logging/1.2"
                         "info/picocli/picocli/4.3.2"
                         "javax/inject/javax.inject/1"
                         "junit/junit/4.12"
                         "net/rubygrapefruit"
                         "org/apache/ant/ant/1.9.6"
                         "org/apache/ant/ant-launcher/1.9.6"
                         "org/apache/commons/commons-compress/1.14"
                         "org/apache/httpcomponents/httpclient/4.5.12"
                         "org/apache/httpcomponents/httpcore/4.4.6"
                         "org/apache/ivy/ivy/2.4.0"
                         "org/apache/maven/maven-aether-provider/3.0"
                         "org/apache/maven/maven-artifact/3.0"
                         "org/apache/maven/maven-compat/3.0"
                         "org/apache/maven/maven-core/3.0"
                         "org/apache/maven/maven-model/3.0"
                         "org/apache/maven/maven-model-builder/3.0"
                         "org/apache/maven/maven-plugin-api/3.0"
                         "org/apache/maven/maven-repository-metadata/3.0"
                         "org/apache/maven/maven-settings/3.0"
                         "org/apache/maven/maven-settings-builder/3.0"
                         "org/apache/xbean/xbean-reflect/4.5"
                         "org/codehaus/groovy/groovy-all/2.4.12"
                         "org/codehaus/plexus/plexus-classworlds/2.6.0"
                         "org/codehaus/plexus/plexus-component-annotations/1.7.1"
                         "org/codehaus/plexus/plexus-container-default/1.7.1"
                         "org/codehaus/plexus/plexus-interpolation/1.26"
                         "org/codehaus/plexus/plexus-utils/3.3.0"
                         "org/fusesource/jansi"
                         "org/hamcrest/hamcrest-core/1.3"
                         "org/ow2/asm/asm/6.0"
                         "org/ow2/asm/asm-commons/6.0"
                         "org/ow2/asm/asm-tree/6.0"
                         "org/slf4j/jul-to-slf4j/1.7.10"
                         "org/slf4j/slf4j-api/1.7.10"
                         "org/sonatype/aether/aether-api/1.13.1"
                         "org/sonatype/aether/aether-impl/1.13.1"
                         "org/sonatype/aether/aether-spi/1.13.1"
                         "org/sonatype/aether/aether-util/1.13.1"
                         "org/sonatype/plexus/plexus-cipher/1.7"
                         "org/sonatype/plexus/plexus-sec-dispatcher/1.4")))))
                   (define guava-jar
                     (car (repository-jars "com/google/guava/guava/20.0")))
                   (define commons-lang-jar
                     (car (repository-jars "commons-lang/commons-lang/2.6")))
	                   (setenv "CLASSPATH"
	                           (string-join launcher-classpath ":"))
                   (setenv "JAVA_TOOL_OPTIONS"
                           (string-append
                            "-Xbootclasspath/a:"
                            (string-join (list guava-jar commons-lang-jar) ":")))
	               (setenv "GRADLE_OPTS" "-Dorg.gradle.daemon=false")
	               (setenv "TERM" "xterm")
	               (invoke
	                "java"
                    "-Dorg.gradle.daemon=false"
                    ;; Use the upstream compile.gradle toolchain setting for
                    ;; platform APIs shared with the Java 8 runtime.
                    (string-append "-Djava7.home=" (assoc-ref inputs "compile-jdk"))
                    "-cp" (getenv "CLASSPATH")
                    "org.gradle.launcher.Main"
	                "--init-script" "init.gradle"
                    "--no-daemon"
	                "--no-build-cache"
	                "--stacktrace"
	                "install"
	                "-PbuildTimestamp=19700101000000+0000"
	                (string-append "-PpromotionCommitId="
	                               ,%gradle-4.2.1-commit)
		                (string-append "-Pgradle_installPath="
			                               (assoc-ref outputs "out"))))))
           (add-after 'build 'check-installed-kotlin-dsl
             (lambda* (#:key inputs outputs #:allow-other-keys)
               (mkdir-p "build/kotlin-dsl-smoke")
               (with-directory-excursion "build/kotlin-dsl-smoke"
                 (call-with-output-file "settings.gradle"
                   (lambda (port)
                     (display "rootProject.name = 'kotlin-dsl-smoke'\n" port)))
                 (call-with-output-file "build.gradle.kts"
                   (lambda (port)
                     (display
                      "tasks.create(\"smoke\").doLast { file(\"kotlin-dsl.ok\").writeText(\"ok\") }\n"
                      port)))
                 (unsetenv "JAVA_TOOL_OPTIONS")
                 (setenv "JAVA_HOME" (assoc-ref inputs "compile-jdk"))
                 (invoke (string-append (assoc-ref outputs "out") "/bin/gradle")
                         "--offline" "--no-daemon" "--gradle-user-home"
                         ".gradle-user-home" "smoke")
                 (unless (file-exists? "kotlin-dsl.ok")
                   (error "The installed Gradle did not execute the Kotlin DSL task")))))))))
    (synopsis "Gradle 4.2.1 build automation tool")
    (description
     "This package builds Gradle 4.2.1 from source for the Kotlin bootstrap
chain, using source-built Gradle Kotlin DSL 0.11.1 modules.")))
