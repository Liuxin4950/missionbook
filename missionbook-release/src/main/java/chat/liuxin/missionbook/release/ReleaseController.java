package chat.liuxin.missionbook.release;

import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.DeserializationFeature;
import tools.jackson.databind.ObjectMapper;
import tools.jackson.databind.ObjectReader;

import java.io.IOException;
import java.net.URI;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

@RestController
@RequestMapping("/api/v1/releases")
public class ReleaseController {
    private static final Set<String> PLATFORMS = Set.of("android", "windows", "web");
    private static final Pattern IDENTIFIER = Pattern.compile("[a-z0-9][a-z0-9_-]{0,31}");
    private static final Pattern SHA256 = Pattern.compile("[0-9a-f]{64}");
    private static final int MAX_MANIFEST_BYTES = 256 * 1024;
    private final Path manifest;
    private final ObjectReader manifestReader;

    public ReleaseController(@Value("${missionbook.release.manifest:}") String manifest, ObjectMapper mapper) {
        this.manifest = manifest.isBlank() ? null : Path.of(manifest);
        this.manifestReader = mapper.readerFor(Release[].class)
                .with(DeserializationFeature.FAIL_ON_TRAILING_TOKENS, DeserializationFeature.FAIL_ON_UNKNOWN_PROPERTIES)
                .without(DeserializationFeature.ACCEPT_FLOAT_AS_INT);
    }

    @GetMapping("/check")
    public ResponseEntity<UpdateCheck> check(@RequestParam String platform, @RequestParam String arch,
                                            @RequestParam String channel, @RequestParam int buildNumber) {
        if (buildNumber < 1) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "invalid_release_target");
        }
        Release latest = matching(platform, arch, channel).stream().findFirst().orElse(null);
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(new UpdateCheck(latest != null && latest.buildNumber() > buildNumber, latest));
    }

    @GetMapping("/history")
    public ResponseEntity<List<Release>> history(@RequestParam String platform, @RequestParam String arch,
                                                 @RequestParam String channel) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(matching(platform, arch, channel));
    }

    private List<Release> matching(String platform, String arch, String channel) {
        if (!PLATFORMS.contains(platform) || !validIdentifier(arch) || !validIdentifier(channel)) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "invalid_release_target");
        }
        return Arrays.stream(readManifest())
                .filter(release -> release.platform().equals(platform) && release.arch().equals(arch)
                        && release.channel().equals(channel))
                .sorted(Comparator.comparingInt(Release::buildNumber).reversed()).toList();
    }

    private Release[] readManifest() {
        if (manifest == null) return new Release[0];
        try (var input = Files.newInputStream(manifest)) {
            var bytes = input.readNBytes(MAX_MANIFEST_BYTES + 1);
            if (bytes.length > MAX_MANIFEST_BYTES) throw new IllegalArgumentException("manifest too large");
            Release[] releases = manifestReader.readValue(bytes);
            if (releases == null) throw new IllegalArgumentException("empty manifest");
            var uniqueBuilds = new HashSet<Build>();
            for (var release : releases) {
                if (release == null || !release.valid() || !uniqueBuilds.add(new Build(release.platform(),
                        release.arch(), release.channel(), release.buildNumber()))) {
                    throw new IllegalArgumentException("invalid or duplicate release");
                }
            }
            return releases;
        } catch (IOException | RuntimeException e) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE, "release_manifest_unavailable", e);
        }
    }

    private static boolean validIdentifier(String value) {
        return value != null && IDENTIFIER.matcher(value).matches();
    }

    private record Build(String platform, String arch, String channel, int buildNumber) {}

    public record UpdateCheck(boolean updateAvailable, Release release) {}

    public record Release(String platform, String arch, String channel, String version, int buildNumber,
                          String notes, URI downloadUrl, String sha256, Integer minimumBuild, java.time.Instant publishedAt) {
        boolean valid() {
            return platform != null && PLATFORMS.contains(platform) && validIdentifier(arch)
                    && validIdentifier(channel) && version != null && !version.isBlank() && version.length() <= 64
                    && buildNumber > 0 && (minimumBuild == null || minimumBuild > 0 && minimumBuild <= buildNumber) && (notes == null || notes.length() <= 10000)
                    && downloadUrl != null && "https".equals(downloadUrl.getScheme())
                    && downloadUrl.getHost() != null && downloadUrl.getUserInfo() == null
                    && (sha256 == null ? "web".equals(platform) : SHA256.matcher(sha256).matches());
        }
    }
}
