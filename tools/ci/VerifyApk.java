import com.android.apksig.ApkVerifier;
import java.io.File;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;

/** Compare the verified signing certificate, independent of SDK log formatting. */
public final class VerifyApk {
    public static void main(String[] args) throws Exception {
        if (args.length != 2) throw new IllegalArgumentException("APK and expected certificate required");
        var result = new ApkVerifier.Builder(new File(args[0])).build().verify();
        if (!result.isVerified()) throw new IllegalStateException("Invalid APK signature");
        var signers = result.getSignerCertificates();
        if (signers.size() != 1 || !Arrays.equals(signers.get(0).getEncoded(), Files.readAllBytes(Path.of(args[1])))) {
            throw new IllegalStateException("Unexpected APK signer");
        }
    }
}
