namespace Jinc.Settings;

// Animation maths shared by the live settings previews.
public sealed partial class MainWindow
{
    private static class Motion
    {
        public static double EaseOut(double t)
        {
            t = Math.Clamp(t, 0, 1);
            double u = 1 - t;
            return 1 - u * u * u;
        }

        public static double EaseOutBack(double t, double s)
        {
            t = Math.Clamp(t, 0, 1) - 1;
            return 1 + (s + 1) * t * t * t + s * t * t;
        }

        // A spring from 0 at rest towards 1, at time t (closed form, as motion::Spring::Step).
        public static double Spring(double t, double response, double damping)
        {
            double w0 = 2 * Math.PI / response, z = damping, y;
            if (Math.Abs(z - 1) < 1e-3)
            {
                y = -Math.Exp(-w0 * t) * (1 + w0 * t);
            }
            else if (z < 1)
            {
                double a = z * w0, wd = w0 * Math.Sqrt(1 - z * z);
                y = -Math.Exp(-a * t) * (Math.Cos(wd * t) + a / wd * Math.Sin(wd * t));
            }
            else
            {
                double q = w0 * Math.Sqrt(z * z - 1), r1 = -z * w0 + q, r2 = -z * w0 - q, c2 = r1 / (r2 - r1);
                y = (-1 - c2) * Math.Exp(r1 * t) + c2 * Math.Exp(r2 * t);
            }
            return 1 + y;
        }

        public static double Approach(double t, double rate) => 1 - Math.Exp(-rate * t);

        // The launch hop (render/bar_painter.cpp): sin², no speed at either end.
        public static double Hop(double t, double seconds)
        {
            if (t <= 0 || t >= seconds) return 0;
            double s = Math.Sin(Math.PI * t / seconds);
            return s * s;
        }
    }
}
