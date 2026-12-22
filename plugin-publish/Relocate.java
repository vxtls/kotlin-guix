import java.io.IOException;
import java.nio.file.*;
import org.objectweb.asm.*;
import org.objectweb.asm.commons.*;

public class Relocate {
    public static void main(String[] args) throws IOException {
        final Path output = Paths.get(args[0]);
        final Remapper remapper = new Remapper() {
            @Override
            public String map(String name) {
                if (name.startsWith("org/apache/commons/io/") ||
                        name.startsWith("org/apache/commons/codec/") ||
                        name.startsWith("oauth/signpost/") ||
                        name.startsWith("com/google/gson/") ||
                        name.startsWith("com/google/gdata/")) {
                    return "com/gradle/publish/plugin/dep/" + name;
                }
                return name;
            }
        };
        for (int i = 1; i < args.length; i++) {
            Path input = Paths.get(args[i]);
            try (java.util.stream.Stream<Path> files = Files.walk(input)) {
                for (Path file : (Iterable<Path>) files.sorted()::iterator) {
                    if (!file.toString().endsWith(".class")) {
                        continue;
                    }
                    ClassReader reader = new ClassReader(Files.readAllBytes(file));
                    ClassWriter writer = new ClassWriter(0);
                    reader.accept(new ClassRemapper(writer, remapper), 0);
                    Path destination = output.resolve(remapper.map(reader.getClassName()) + ".class");
                    Files.createDirectories(destination.getParent());
                    Files.write(destination, writer.toByteArray());
                }
            }
        }
    }
}
