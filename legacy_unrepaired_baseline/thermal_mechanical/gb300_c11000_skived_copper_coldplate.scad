// =============================================================================
// File: thermal_mechanical/gb300_c11000_skived_copper_coldplate.scad
// Description: Parametric 3D CAD Model of the GB300-Style C11000 Skived Copper
//              Micro-Channel Liquid Coldplate (<0.3mm fins, 0.013 C/W)
// =============================================================================
$fn = 48;
coldplate_length = 118.0; // Covers West VRM + 38x38mm RISC-V/HBM3E BGA + East VRM
coldplate_width  = 78.0;
base_thickness   = 3.5;
fin_height       = 4.2;
fin_pitch        = 0.55;  // 0.25mm skived copper fin + 0.30mm microchannel gap

module gb300_copper_coldplate() {
    difference() {
        union() {
            cube([coldplate_length, coldplate_width, base_thickness], center=true);
            for (x = [-22 : fin_pitch : 22]) {
                translate([x, 0, base_thickness/2 + fin_height/2])
                    cube([0.25, 42.0, fin_height], center=true);
            }
        }
        translate([0, 0, -base_thickness/2])
            difference() {
                cube([44.0, 44.0, 1.2], center=true);
                cube([41.0, 41.0, 1.4], center=true);
            }
        for (dx = [-35, 35], dy = [-35, 35]) {
            translate([dx, dy, 0]) cylinder(h=12, d=4.2, center=true);
        }
    }
}
gb300_copper_coldplate();
